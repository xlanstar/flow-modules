// What the generated kernels share.
#pragma once

#include <metal_stdlib>

#include "Kernels.h"

namespace fsrcnnx {

using shared::add;

/// `sum + weights * value`
inline half4 add(half4 sum, half4 weights, half value) {
    return metal::fma(weights, half4(value), sum);
}

/// `sum + weights * value`
inline half4 add(half4 sum, metal::half2x4 weights, half2 value) {
    return metal::fma(weights[0], half4(value.x), metal::fma(weights[1], half4(value.y), sum));
}

/// `sum + weights * value`, rounded only when stored
inline float4 add(float4 sum, metal::half4x4 weights, half4 value) {
    sum = metal::fma(float4(weights[3]), float4(value.w), sum);
    sum = metal::fma(float4(weights[2]), float4(value.z), sum);
    sum = metal::fma(float4(weights[1]), float4(value.y), sum);
    return metal::fma(float4(weights[0]), float4(value.x), sum);
}

/// mpv's `NAME_texOff`: the texel at an offset, clamped to the edge.
constexpr metal::sampler texel(metal::coord::pixel, metal::filter::nearest, metal::address::clamp_to_edge);

inline half4 prelu(half4 value, half4 slopes) {
    return metal::select(value, slopes * value, value < 0.0h);
}

/// The aggregation: a channel for each of the 2×2 output pixels of the input pixel `gid`, column by column.
inline void write_x2(metal::texture2d<half, metal::access::write> output, uint2 gid, half4 channels) {
    for (uint i = 0; i < 4; i++) {
        output.write(half4(channels[i]), 2 * gid + uint2(i >> 1, i & 1));
    }
}

}  // namespace fsrcnnx
