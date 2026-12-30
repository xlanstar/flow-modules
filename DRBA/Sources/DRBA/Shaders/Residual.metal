#include "Convolution.h"

// The residual convolutions, `leakyReLU(3 x 3 convolution + input)`, are three quarters of the network. As Winograd's
// F(2 x 2, 3 x 3) they take 16 products for each 2 x 2 pixels instead of 36; its matrices keep half precision. A tile is
// 4 x 4 input pixels, of which it computes the inner 2 x 2.

/// Of the 16 coefficients of a tile, the first index in `coefficients`; the tiles come in rows, in blocks of 16.
inline int coefficientStride(int2 size) {
    const int2 tiles = (size + 1) / 2;
    return (tiles.x * tiles.y + blockPixels - 1) / blockPixels * blockPixels;
}

inline void transformInput(thread half4 *values, int step) {
    const half4 a = values[0], b = values[step], c = values[2 * step], d = values[3 * step];
    values[0] = a - c;
    values[step] = b + c;
    values[2 * step] = c - b;
    values[3 * step] = b - d;
}

/// A thread for each `half4` of a tile, all of a tile in one threadgroup.
template <int Channels>
kernel void residualTransform(
    device const half4 *pixels [[buffer(0)]],
    device half4 *coefficients [[buffer(1)]],
    constant int2 &size [[buffer(3)]],
    uint3 gridPosition [[thread_position_in_grid]]
) {
    const int3 position = int3(gridPosition);
    const int slices = Channels / 4;
    const int2 tile = position.yz;
    half4 values[16];
    // Up to a row and a column past the border, zeros too, for an odd size.
    const int corner = pixelIndex(2 * tile - 1, size.x, slices) + position.x;
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) values[4 * y + x] = pixels[corner + (y * (size.x + 2) + x) * slices];
    }
    for (int y = 0; y < 4; y++) transformInput(values + 4 * y, 1);
    for (int x = 0; x < 4; x++) transformInput(values + x, 4);
    const int index = (tile.y * ((size.x + 1) / 2) + tile.x) * slices + position.x;
    const int stride = coefficientStride(size) * slices;
    for (int coefficient = 0; coefficient < 16; coefficient++) coefficients[coefficient * stride + index] = values[coefficient];
}

/// The products, 16 tiles x 16 channels for each coefficient, and the transform back, added to `pixels` in place.
/// A threadgroup for each 16 tiles and 16 channels.
template <int Channels>
kernel void residualMultiply(
    device const half *coefficients [[buffer(0)]],
    device half4 *pixels [[buffer(1)]],
    device const half *weights [[buffer(2)]],
    constant int2 &size [[buffer(3)]],
    uint2 gridGroup [[threadgroup_position_in_grid]],
    uint simdgroup [[simdgroup_index_in_threadgroup]],
    uint simdgroups [[simdgroups_per_threadgroup]],
    uint lane [[thread_index_in_threadgroup]]
) {
    const int2 group = int2(gridGroup);
    threadgroup half4 products[16 * 64];
    const int stride = coefficientStride(size);
    for (int coefficient = int(simdgroup); coefficient < 16; coefficient += int(simdgroups)) {
        device const half *next = weights + Channels + (group.y * 16 + coefficient) * Channels * blockChannels;
        BlockSum sum;
        sum.add<Channels>(coefficients + (coefficient * stride + group.x * blockPixels) * Channels, Channels, next);
        sum.store((threadgroup half *)(products + coefficient * 64));
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const int tilesAcross = (size.x + 1) / 2;
    const int slice = group.y * blockChannels / 4 + int(lane) % 4;
    const int tile = group.x * blockPixels + int(lane) / 4;
    const int2 first = 2 * int2(tile % tilesAcross, tile / tilesAcross);
    if (lane >= 64 || first.y >= size.y) return;
    threadgroup const half4 *values = products + lane;
    half4 rows[2][4];
    for (int x = 0; x < 4; x++) {
        const half4 a = values[64 * x], b = values[64 * (4 + x)], c = values[64 * (8 + x)], d = values[64 * (12 + x)];
        rows[0][x] = a + b + c;
        rows[1][x] = b - c - d;
    }
    const half4 bias = ((device const half4 *)weights)[slice];
    for (int y = 0; y < 2; y++) {
        const half4 a = rows[y][0], b = rows[y][1], c = rows[y][2], d = rows[y][3];
        const half4 results[2] = {a + b + c, b - c - d};
        for (int x = 0; x < 2; x++) {
            const int2 pixel = first + int2(x, y);
            if (any(pixel >= size)) continue;
            const int index = pixelIndex(pixel, size.x, Channels / 4) + slice;
            pixels[index] = leakyReLU(results[x] + bias + pixels[index]);
        }
    }
}

#define RESIDUAL(channels) \
    template [[host_name("residualTransform_" #channels)]] kernel void residualTransform<channels>(device const half4 *, device half4 *, constant int2 &, uint3); \
    template [[host_name("residualMultiply_" #channels)]] kernel void residualMultiply<channels>(device const half *, device half4 *, device const half *, constant int2 &, uint2, uint, uint, uint);

RESIDUAL(192)
RESIDUAL(128)
RESIDUAL(96)
