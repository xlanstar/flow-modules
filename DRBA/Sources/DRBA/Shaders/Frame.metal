#include "DRBA.h"

// Once for each source frame: its pictures, the encoder's features, and how similar it is to the frame before.

/// How to read R'G'B' from a frame's planes.
struct Source {
    /// Rows of the matrix from the samples Y', Cb, Cr, and 1.
    float4 red, green, blue;
    /// Luma pixels for each chroma one, and the position of a chroma sample from their middle.
    float2 chromaScale, chromaOffset;
    /// Cr is a plane of its own.
    int isTriPlanar;
};

struct Planes {
    texture2d<float> luma [[texture(0)]];
    texture2d<float> chroma [[texture(1)]];
    texture2d<float> cr [[texture(2)]];
};

/// `position`: in luma pixels.
inline half3 sampleRGB(Planes planes, constant Source &source, float2 position) {
    constexpr sampler linear(coord::pixel, address::clamp_to_edge, filter::linear);
    const float2 chromaPosition = (position - source.chromaOffset) / source.chromaScale;
    float4 value(planes.luma.sample(linear, position).x, planes.chroma.sample(linear, chromaPosition).xy, 1);
    if (source.isTriPlanar) value.z = planes.cr.sample(linear, chromaPosition).x;
    return half3(float3(dot(source.red, value), dot(source.green, value), dot(source.blue, value)));
}

/// The frame's picture at a level of `size`, `scale` times as small: bilinear, which at an even scale is the mean of the
/// 2 x 2 middle pixels. The sampler's clamp repeats the edge as padding.
kernel void shrinkPicture(
    Planes planes,
    device half4 *frame [[buffer(1)]],
    constant int2 &size [[buffer(3)]],
    constant Source &source [[buffer(4)]],
    constant int &scale [[buffer(5)]],
    uint2 gridPixel [[thread_position_in_grid]]
) {
    const int2 pixel = int2(gridPixel);
    const half3 rgb = sampleRGB(planes, source, (float2(pixel) + 0.5f) * scale);
    frame[pixelIndex(pixel, size.x, frameSlices) + featureSlices] = half4(rgb, 0);
}

/// `step`: luma pixels for each of the thumbnail's.
kernel void shrinkToThumbnail(
    Planes planes,
    device packed_half3 *thumbnail [[buffer(1)]],
    constant float2 &step [[buffer(3)]],
    constant Source &source [[buffer(4)]],
    uint2 gridPixel [[thread_position_in_grid]]
) {
    const int2 pixel = int2(gridPixel);
    thumbnail[pixel.y * thumbnailSize + pixel.x] = sampleRGB(planes, source, (float2(pixel) + 0.5f) * step);
}

/// The encoder's first convolution, 3 x 3 of stride 2 on the picture at level 2. `size`: of the output.
kernel void encodePicture(
    device const half4 *frame [[buffer(0)]],
    device half4 *output [[buffer(1)]],
    device const half4 *weights [[buffer(2)]],
    constant int2 &size [[buffer(3)]],
    uint3 gridPosition [[thread_position_in_grid]]
) {
    const int3 position = int3(gridPosition);
    const int slice = position.x;
    const int2 pixel = position.yz;
    half4 sum = weights[slice];
    for (int tap = 0; tap < 9; tap++) {
        const int2 source = 2 * pixel + int2(tap % 3, tap / 3) - 1;
        const half4 picture = frame[pixelIndex(source, 2 * size.x, frameSlices) + featureSlices];
        for (int channel = 0; channel < 3; channel++) sum += picture[channel] * weights[4 + (tap * 8 + channel) * 4 + slice];
    }
    output[pixelIndex(pixel, size.x, 4) + slice] = leakyReLU(sum);
}

/// Level 2's features at a level of `size`, `scale` times as small, as `shrinkPicture`.
kernel void shrinkFeatures(
    device const half4 *input [[buffer(0)]],
    device half4 *frame [[buffer(1)]],
    constant int2 &size [[buffer(3)]],
    constant int &scale [[buffer(5)]],
    uint3 gridPosition [[thread_position_in_grid]]
) {
    const int3 position = int3(gridPosition);
    const int slice = position.x;
    const int2 pixel = position.yz;
    half4 sum = 0;
    for (int corner = 0; corner < 4; corner++) {
        const int2 source = scale * pixel + scale / 2 - 1 + int2(corner % 2, corner / 2);
        sum += input[pixelIndex(source, scale * size.x, frameSlices) + slice];
    }
    frame[pixelIndex(pixel, size.x, frameSlices) + slice] = sum * 0.25h;
}

// MARK: Cuts

/// SSIM of two thumbnails, the mean of each row, as DistilDRBA's `check_scene`: a Gaussian window of 11 with a deviation
/// of 1.5 over x, y, and the three channels too, with repeated edges. A threadgroup for each row.
kernel void compareThumbnails(
    device const packed_half3 *thumbnail [[buffer(0)]],
    device float *similarity [[buffer(1)]],
    device const packed_half3 *before [[buffer(2)]],
    uint2 gridPixel [[thread_position_in_grid]]
) {
    const int2 pixel = int2(gridPixel);
    const int radius = 5;
    float window[2 * radius + 1];
    float total = 0;
    for (int offset = -radius; offset <= radius; offset++) total += window[offset + radius] = exp(offset * offset / -4.5f);
    // What each channel takes from the others.
    float3x3 channels(0.0f);
    for (int channel = 0; channel < 3; channel++) {
        for (int offset = -radius; offset <= radius; offset++) {
            channels[clamp(channel + offset, 0, 2)][channel] += window[offset + radius] / total;
        }
    }
    float3 meanA = 0, meanB = 0, squareA = 0, squareB = 0, product = 0;
    for (int y = -radius; y <= radius; y++) {
        for (int x = -radius; x <= radius; x++) {
            const int2 source = clamp(pixel + int2(x, y), 0, thumbnailSize - 1);
            const float weight = window[x + radius] * window[y + radius] / (total * total);
            const float3 a = float3(half3(thumbnail[source.y * thumbnailSize + source.x]));
            const float3 b = float3(half3(before[source.y * thumbnailSize + source.x]));
            meanA += weight * a;
            meanB += weight * b;
            squareA += weight * a * a;
            squareB += weight * b * b;
            product += weight * a * b;
        }
    }
    meanA = channels * meanA;
    meanB = channels * meanB;
    const float3 varianceA = channels * squareA - meanA * meanA;
    const float3 varianceB = channels * squareB - meanB * meanB;
    const float3 covariance = channels * product - meanA * meanB;
    const float c1 = 0.01f * 0.01f, c2 = 0.03f * 0.03f;
    const float3 ssim = (2 * meanA * meanB + c1) * (2 * covariance + c2)
        / ((meanA * meanA + meanB * meanB + c1) * (varianceA + varianceB + c2));
    const float mean = simd_sum(dot(ssim, 1.0f / 3)) / thumbnailSize;
    if (simd_is_first()) similarity[pixel.y] = mean;
}

kernel void findCut(device const float *similarity [[buffer(0)]], device Change &change [[buffer(1)]]) {
    // DistilDRBA's default.
    const float threshold = 0.3f;
    float sum = 0;
    for (int row = 0; row < thumbnailSize; row++) sum += similarity[row];
    change.isCut = sum / thumbnailSize < threshold;
}

/// Where two pictures at level 2, all that the blocks see of the frames, differ by more than compression does. A thread
/// for each 4 x 4 pixels.
kernel void findChange(
    device const half4 *frame [[buffer(0)]],
    device atomic_int *change [[buffer(1)]],
    device const half4 *before [[buffer(2)]],
    constant int2 &size [[buffer(3)]],
    uint2 gridBlock [[thread_position_in_grid]]
) {
    // Means of a block. Repeated frames of a clip at a low bit rate differ by up to 1.8 of 255 in luma and, as chroma is
    // coarser, 4.2 in one of R'G'B'; motion by over 3.5 and 7.
    const half lumaThreshold = 2.0h / 255, colorThreshold = 6.0h / 255;
    const int2 first = 4 * int2(gridBlock);
    half4 sum = 0;
    for (int index = 0; index < 16; index++) {
        const int source = pixelIndex(first + int2(index % 4, index / 4), size.x, frameSlices) + featureSlices;
        const half3 difference = frame[source].xyz - before[source].xyz;
        sum += abs(half4(difference, dot(difference, half3(0.2126h, 0.7152h, 0.0722h))));
    }
    if (sum.w <= 16 * lumaThreshold && max3(sum.x, sum.y, sum.z) <= 16 * colorThreshold) return;
    // `Change`, after `isCut` and its padding.
    atomic_fetch_min_explicit(change + 2, first.x, memory_order_relaxed);
    atomic_fetch_min_explicit(change + 3, first.y, memory_order_relaxed);
    atomic_fetch_max_explicit(change + 4, first.x + 4, memory_order_relaxed);
    atomic_fetch_max_explicit(change + 5, first.y + 4, memory_order_relaxed);
}

/// Leaves out what is across a cut: the output is the middle frame if the cut is in its interval; a third frame beyond a
/// cut is the middle one, as past the end of the stream.
kernel void selectFrames(
    device const Change *changes [[buffer(0)]],
    device Selection &selection [[buffer(1)]],
    constant Request &request [[buffer(4)]]
) {
    const int middle = request.slots[1];
    bool isCut[2];
    for (int side = 0; side < 2; side++) {
        // Each slot has the change from the frame before it.
        const int later = request.slots[side + 1];
        isCut[side] = request.slots[side] != later && changes[later].isCut;
    }
    const int side = request.time < 1 ? 0 : 1;
    selection.time = request.time;
    selection.slots[0] = isCut[0] ? middle : request.slots[0];
    selection.slots[1] = middle;
    selection.slots[2] = isCut[1] ? middle : request.slots[2];
    selection.outer = selection.slots[2 * side];
    device const Change &change = changes[request.slots[side + 1]];
    selection.isHeld = isCut[side] || change.first.x >= change.last.x;
    selection.origin = request.origin;
    selection.size = request.size;
}
