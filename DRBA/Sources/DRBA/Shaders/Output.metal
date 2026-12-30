#include "DRBA.h"

// Once for each output: what the blocks read besides the frames' features, and the picture.

/// For block 0: the three pictures and the time.
kernel void gather(
    device half4 *output [[buffer(1)]],
    constant Extent &extent [[buffer(3)]],
    device const Selection &selection [[buffer(4)]],
    device const half4 *frames [[buffer(5)]],
    uint2 gridPixel [[thread_position_in_grid]]
) {
    const int2 pixel = int2(gridPixel);
    const int slices = 4;
    const int source = pixelIndex(pixel + selection.origin * extent.cell, extent.frameSize.x, frameSlices) + featureSlices;
    output += pixelIndex(pixel, extent.size.x, slices);
    for (int frame = 0; frame < slotCount; frame++) output[frame] = frameInSlot(frames, selection.slots[frame], extent.frameSize)[source];
    output[0].w = half(selection.time);
}

/// A frame at a level, `flow` away from the pixel, with its edge repeated.
struct Warp {
    device const half4 *corners[4];
    half4 weights;

    Warp(device const half4 *frame, int2 size, int2 pixel, half2 flow) {
        const float2 position = clamp(float2(pixel) + float2(flow), 0.0f, float2(size - 1));
        const int2 first = int2(position);
        const int2 last = min(first + 1, size - 1);
        const half2 part = half2(fract(position));
        corners[0] = frame + pixelIndex(first, size.x, frameSlices);
        corners[1] = frame + pixelIndex(int2(last.x, first.y), size.x, frameSlices);
        corners[2] = frame + pixelIndex(int2(first.x, last.y), size.x, frameSlices);
        corners[3] = frame + pixelIndex(last, size.x, frameSlices);
        weights = half4((1 - part.x) * (1 - part.y), part.x * (1 - part.y), (1 - part.x) * part.y, part.x * part.y);
    }

    half4 operator[](int slice) const thread {
        return corners[0][slice] * weights[0] + corners[1][slice] * weights[1] + corners[2][slice] * weights[2] + corners[3][slice] * weights[3];
    }
};

/// For blocks 1 and 2: what the block before computed at half the `size`, twice as large, and the two frames of the
/// interval warped by its flow.
kernel void gatherWarped(
    device const half4 *before [[buffer(0)]],
    device half4 *output [[buffer(1)]],
    constant Extent &extent [[buffer(3)]],
    device const Selection &selection [[buffer(4)]],
    device const half4 *frames [[buffer(5)]],
    uint2 gridPixel [[thread_position_in_grid]]
) {
    const int2 pixel = int2(gridPixel);
    const int2 size = extent.size;
    // Bilinear with aligned corners off: 9/16 of the nearest pixel, 3/16 of its two neighbors on this side, 1/16.
    const int2 nearest = pixel / 2;
    const int2 other = clamp(nearest + 2 * (pixel % 2) - 1, 0, size / 2 - 1);
    device const half4 *corners[4] = {
        before + (nearest.y * size.x / 2 + nearest.x) * outputSlices, before + (nearest.y * size.x / 2 + other.x) * outputSlices,
        before + (other.y * size.x / 2 + nearest.x) * outputSlices, before + (other.y * size.x / 2 + other.x) * outputSlices,
    };
    half4 values[outputSlices];
    for (int slice = 0; slice < outputSlices; slice++) {
        values[slice] = corners[0][slice] * 0.5625h + (corners[1][slice] + corners[2][slice]) * 0.1875h + corners[3][slice] * 0.0625h;
    }
    const half4 flow = 2 * values[0];

    const int slices = 16;
    output += pixelIndex(pixel, size.x, slices);
    const int2 framePixel = pixel + selection.origin * extent.cell;
    const Warp middle(frameInSlot(frames, selection.slots[1], extent.frameSize), extent.frameSize, framePixel, flow.xy);
    const Warp outer(frameInSlot(frames, selection.outer, extent.frameSize), extent.frameSize, framePixel, flow.zw);
    const int source = pixelIndex(framePixel, extent.frameSize.x, frameSlices) + featureSlices;
    half4 pictures[slotCount];
    for (int frame = 0; frame < slotCount; frame++) pictures[frame] = frameInSlot(frames, selection.slots[frame], extent.frameSize)[source];
    output[0] = half4(pictures[0].xyz, half(selection.time));
    output[1] = half4(pictures[1].xyz, values[3].x);
    output[2] = pictures[2];
    output[3] = middle[featureSlices];
    output[4] = outer[featureSlices];
    for (int slice = 0; slice < featureSlices; slice++) {
        output[5 + slice] = middle[slice];
        output[9 + slice] = outer[slice];
    }
    output[13] = values[1];
    output[14] = values[2];
    output[15] = flow;
}

/// The last block's result as textures, for the sampler.
kernel void storeFlow(
    device const half4 *input [[buffer(0)]],
    constant int2 &size [[buffer(3)]],
    texture2d<half, access::write> flow [[texture(0)]],
    texture2d<half, access::write> mask [[texture(1)]],
    uint2 pixel [[thread_position_in_grid]]
) {
    device const half4 *values = input + (int(pixel.y) * size.x + int(pixel.x)) * finalSlices;
    flow.write(values[0], pixel);
    mask.write(values[1], pixel);
}

/// How to read the flow for a plane.
struct PlaneGeometry {
    /// Luma pixels for each of the plane's, and the position of a sample from their middle.
    float2 scale, offset;
    /// Luma pixels for each of the flow's.
    float flowScale;
};

/// A plane of the output: the interval's two frames warped and mixed. Both are linear in the samples, so on the planes as
/// stored they give what they would on R'G'B'. Beyond the part that the blocks computed, the middle frame.
kernel void mergePlane(
    texture2d<half> flow [[texture(0)]],
    texture2d<half> mask [[texture(1)]],
    texture2d<float> middle [[texture(2)]],
    texture2d<float> outer [[texture(3)]],
    texture2d<float, access::write> output [[texture(4)]],
    constant PlaneGeometry &geometry [[buffer(3)]],
    device const Selection &selection [[buffer(4)]],
    uint2 pixel [[thread_position_in_grid]]
) {
    // In pixels of the flow, whose first one is the part's.
    const float2 flowPosition = ((float2(pixel) + 0.5f) * geometry.scale + geometry.offset) / geometry.flowScale;
    const float2 flowSize = float2(selection.size * cellSize);
    const float2 partPosition = flowPosition - float2(selection.origin * cellSize);
    // A part at the edge of the picture reaches beyond it.
    const bool isOutside = any(partPosition < 0 && selection.origin > 0) || any(partPosition >= flowSize);
    if (selection.isHeld || isOutside) {
        output.write(middle.read(pixel), pixel);
        return;
    }
    constexpr sampler linear(coord::pixel, address::clamp_to_edge, filter::linear);
    const float2 position = float2(pixel) + 0.5f;
    const float2 flowSample = clamp(partPosition, 0.5f, flowSize - 0.5f);
    const float4 motion = float4(flow.sample(linear, flowSample)) * geometry.flowScale / geometry.scale.xyxy;
    const float weight = 1 / (1 + exp(-float(mask.sample(linear, flowSample).x)));
    output.write(mix(outer.sample(linear, position + motion.zw), middle.sample(linear, position + motion.xy), weight), pixel);
}

/// The output is an input frame.
kernel void copyPlane(
    texture2d<float> middle [[texture(2)]],
    texture2d<float, access::write> output [[texture(4)]],
    uint2 pixel [[thread_position_in_grid]]
) {
    output.write(middle.read(pixel), pixel);
}
