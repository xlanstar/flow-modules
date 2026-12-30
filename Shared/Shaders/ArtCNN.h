// What the kernels of ArtCNN's architecture share, which Shared/scripts/artcnn_msl.py writes.
#pragma once

#include <metal_stdlib>

#include "Kernels.h"

namespace artcnn {

using shared::add;

/// `sum + weights * value`
inline half4 add(half4 sum, half4 weights, half value) {
    return metal::fma(weights, half4(value), sum);
}

/// The texel at an offset, 0 outside the picture, as the networks are trained.
constexpr metal::sampler texel(metal::coord::pixel, metal::filter::nearest, metal::address::clamp_to_zero);

/// Depth-to-Space: a channel for each of the 2×2 output pixels of the input pixel `gid`.
inline void write_x2(metal::texture2d<half, metal::access::write> output, uint2 gid, half4 channels) {
    channels = metal::saturate(channels);
    for (uint i = 0; i < 4; i++) {
        output.write(half4(channels[i]), 2 * gid + uint2(i & 1, i >> 1));
    }
}

}  // namespace artcnn
