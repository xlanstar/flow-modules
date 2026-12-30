#include "Convolution.h"

// Weights begin with a bias for each output channel. Then, for each 16 output channels and each tap, 8 x 16 values for
// each 8 input channels (scripts/generate.py).

/// 3 x 3, `Stride` 1 or 2. `size`: of the output. A threadgroup for each 16 pixels of a row and 16 output channels.
template <int Inputs, int Outputs, int Stride>
kernel void convolve(
    device const half *input [[buffer(0)]],
    device half4 *output [[buffer(1)]],
    device const half *weights [[buffer(2)]],
    constant int2 &size [[buffer(3)]],
    uint3 gridGroup [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_threadgroup]]
) {
    const int3 group = int3(gridGroup);
    threadgroup half4 block[64];
    const int row = Stride * size.x + 2;
    device const half *corner = input + (group.y * Stride * row + group.x * blockPixels * Stride) * Inputs;
    device const half *next = weights + Outputs + group.z * 9 * Inputs * blockChannels;
    BlockSum sum;
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            sum.add<Inputs>(corner + (y * row + x) * Inputs, Stride * Inputs, next);
        }
    }
    sum.store((threadgroup half *)block);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (int index = int(lane); index < 64; index += 32) {
        const int2 pixel(group.x * blockPixels + index / 4, group.y);
        if (pixel.x >= size.x) continue;
        const int slice = group.z * blockChannels / 4 + index % 4;
        const half4 bias = ((device const half4 *)weights)[slice];
        output[pixelIndex(pixel, size.x, Outputs / 4) + slice] = leakyReLU(block[index] + bias);
    }
}

template [[host_name("convolve_16_16")]] kernel void convolve<16, 16, 1>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);
template [[host_name("convolve_96_192")]] kernel void convolve<96, 192, 2>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);
template [[host_name("convolve_64_128")]] kernel void convolve<64, 128, 2>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);
template [[host_name("convolve_48_96")]] kernel void convolve<48, 96, 2>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);

/// The first convolution of a block, of stride 2, in two parts. This one is of the features of the three frames, read in
/// place: every output between the same frames has the same. The sums, without a border. `extent`: of the input.
template <int Rest, int Outputs>
kernel void convolveFeatures(
    device half4 *sums [[buffer(1)]],
    device const half *weights [[buffer(2)]],
    constant Extent &extent [[buffer(3)]],
    device const Selection &selection [[buffer(4)]],
    device const half4 *frames [[buffer(5)]],
    uint3 gridGroup [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_threadgroup]]
) {
    const int3 group = int3(gridGroup);
    threadgroup half4 block[64];
    const int2 size = extent.size / 2;
    const int row = extent.frameSize.x + 2;
    const int2 corner = int2(group.x * blockPixels, group.y) * 2 + selection.origin * extent.cell;
    device const half *next = weights + Outputs + group.z * 9 * (slotCount * featureSlices * 4 + Rest) * blockChannels;
    const int frameChannels = frameSlices * 4;
    device const half *features[slotCount];
    for (int frame = 0; frame < slotCount; frame++) {
        features[frame] = (device const half *)frameInSlot(frames, selection.slots[frame], extent.frameSize) + (corner.y * row + corner.x) * frameChannels;
    }
    BlockSum sum;
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            for (int frame = 0; frame < slotCount; frame++) {
                sum.add<featureSlices * 4>(features[frame] + (y * row + x) * frameChannels, 2 * frameChannels, next);
            }
            next += Rest * blockChannels;
        }
    }
    sum.store((threadgroup half *)block);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (int index = int(lane); index < 64; index += 32) {
        const int2 pixel(group.x * blockPixels + index / 4, group.y);
        if (pixel.x >= size.x) continue;
        sums[(pixel.y * size.x + pixel.x) * Outputs / 4 + group.z * blockChannels / 4 + index % 4] = block[index];
    }
}

/// The other part, of the `Rest` channels that `gather` wrote, and the end of both.
template <int Rest, int Outputs>
kernel void convolveInput(
    device const half *rest [[buffer(0)]],
    device half4 *output [[buffer(1)]],
    device const half *weights [[buffer(2)]],
    constant Extent &extent [[buffer(3)]],
    device const half4 *sums [[buffer(4)]],
    uint3 gridGroup [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_threadgroup]]
) {
    const int3 group = int3(gridGroup);
    threadgroup half4 block[64];
    const int2 size = extent.size / 2;
    const int row = extent.size.x + 2;
    const int corner = group.y * 2 * row + group.x * blockPixels * 2;
    const int features = slotCount * featureSlices * 4;
    device const half *next = weights + Outputs + group.z * 9 * (features + Rest) * blockChannels;
    BlockSum sum;
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            next += features * blockChannels;
            sum.add<Rest>(rest + (corner + y * row + x) * Rest, 2 * Rest, next);
        }
    }
    sum.store((threadgroup half *)block);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (int index = int(lane); index < 64; index += 32) {
        const int2 pixel(group.x * blockPixels + index / 4, group.y);
        if (pixel.x >= size.x) continue;
        const int slice = group.z * blockChannels / 4 + index % 4;
        const half4 bias = ((device const half4 *)weights)[slice];
        const half4 value = block[index] + sums[(pixel.y * size.x + pixel.x) * Outputs / 4 + slice] + bias;
        output[pixelIndex(pixel, size.x, Outputs / 4) + slice] = leakyReLU(value);
    }
}

#define INPUT(rest, outputs) \
    template [[host_name("convolveFeatures_" #outputs)]] kernel void convolveFeatures<rest, outputs>(device half4 *, device const half *, constant Extent &, device const Selection &, device const half4 *, uint3, uint); \
    template [[host_name("convolveInput_" #outputs)]] kernel void convolveInput<rest, outputs>(device const half *, device half4 *, device const half *, constant Extent &, device const half4 *, uint3, uint);

INPUT(16, 96)
INPUT(64, 64)
INPUT(64, 48)

/// The sums of a transposed 4 x 4 convolution of stride 2 for 16 input pixels from `pixel` on: at each, the output pixel
/// 2 * `pixel` + `parity`, which only four taps reach. `next`: the weights of that parity.
template <int Inputs>
inline BlockSum transposedSum(device const half *input, int width, int2 pixel, int2 parity, device const half *next) {
    BlockSum sum;
    for (int y = 0; y < 2; y++) {
        for (int x = 0; x < 2; x++) {
            const int2 tap = pixel + parity + int2(x, y);
            sum.add<Inputs>(input + (tap.y * (width + 2) + tap.x) * Inputs, Inputs, next);
        }
    }
    return sum;
}

/// The end of the encoder: the features of a frame at level 2. `size`: of the input. A threadgroup for each 16 pixels of
/// a row and parity.
kernel void upsampleFeatures(
    device const half *input [[buffer(0)]],
    device half4 *frame [[buffer(1)]],
    device const half *weights [[buffer(2)]],
    constant int2 &size [[buffer(3)]],
    uint3 gridGroup [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_threadgroup]]
) {
    const int3 group = int3(gridGroup);
    threadgroup half4 block[64];
    const int2 parity(group.z % 2, group.z / 2);
    const int2 first(group.x * blockPixels, group.y);
    transposedSum<16>(input, size.x, first, parity, weights + 16 + group.z * 4 * 16 * blockChannels).store((threadgroup half *)block);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (int index = int(lane); index < 64; index += 32) {
        const int2 pixel = first + int2(index / 4, 0);
        if (pixel.x >= size.x) continue;
        const half4 bias = ((device const half4 *)weights)[index % 4];
        frame[pixelIndex(2 * pixel + parity, 2 * size.x, frameSlices) + index % 4] = block[index] + bias;
    }
}

/// The end of a block with its pixel shuffle: `Slices` half4 for each of 4 x 4 output pixels of an input pixel, without a
/// border. `size`: of the input. A threadgroup for each 16 pixels of a row and 16 of the channels of the four parities.
template <int Inputs, int Slices>
kernel void upsampleBlock(
    device const half *input [[buffer(0)]],
    device half4 *output [[buffer(1)]],
    device const half *weights [[buffer(2)]],
    constant int2 &size [[buffer(3)]],
    uint3 gridGroup [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_threadgroup]]
) {
    const int3 group = int3(gridGroup);
    threadgroup half4 block[64];
    const int parityIndex = group.z / Slices;
    const int firstSlice = group.z % Slices * blockChannels / 4;
    const int2 parity(parityIndex % 2, parityIndex / 2);
    const int2 first(group.x * blockPixels, group.y);
    transposedSum<Inputs>(input, size.x, first, parity, weights + 16 * Slices + group.z * 4 * Inputs * blockChannels).store((threadgroup half *)block);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (int index = int(lane); index < 64; index += 32) {
        const int2 pixel = first + int2(index / 4, 0);
        if (pixel.x >= size.x) continue;
        const int slice = firstSlice + index % 4;
        const int2 shuffled(slice / Slices % 2, slice / Slices / 2);
        const int2 target = 2 * (2 * pixel + parity) + shuffled;
        const half4 bias = ((device const half4 *)weights)[slice];
        output[(target.y * 4 * size.x + target.x) * Slices + slice % Slices] = block[index] + bias;
    }
}

template [[host_name("upsampleBlock_192")]] kernel void upsampleBlock<192, outputSlices>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);
template [[host_name("upsampleBlock_128")]] kernel void upsampleBlock<128, outputSlices>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);
template [[host_name("upsampleBlock_96")]] kernel void upsampleBlock<96, finalSlices>(device const half *, device half4 *, device const half *, constant int2 &, uint3, uint);
