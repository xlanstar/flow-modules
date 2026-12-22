// What the generated kernels share.
#pragma once

#include <metal_stdlib>

#include "Kernels.h"

namespace artcnn {

/// The texel at an offset, 0 outside the picture, as the networks are trained.
constexpr metal::sampler texel(metal::coord::pixel, metal::filter::nearest, metal::address::clamp_to_zero);

// Chains of fma: an operation less per channel than a product and a sum.

/// `sum + weights * value`
inline half4 add(half4 sum, metal::half4x4 weights, half4 value) {
    sum = metal::fma(weights[3], half4(value.w), sum);
    sum = metal::fma(weights[2], half4(value.z), sum);
    sum = metal::fma(weights[1], half4(value.y), sum);
    return metal::fma(weights[0], half4(value.x), sum);
}

/// `sum + weights * value`
inline half4 add(half4 sum, half4 weights, half value) {
    return metal::fma(weights, half4(value), sum);
}

/// Depth-to-Space: a channel for each of the 2×2 output pixels of the input pixel `gid`.
inline void write_x2(metal::texture2d<half, metal::access::write> output, uint2 gid, half4 channels) {
    channels = metal::saturate(channels);
    for (uint i = 0; i < 4; i++) {
        output.write(half4(channels[i]), 2 * gid + uint2(i & 1, i >> 1));
    }
}

}  // namespace artcnn
