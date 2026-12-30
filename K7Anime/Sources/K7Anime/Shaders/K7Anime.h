// What the generated kernels share.
#pragma once

#include <metal_stdlib>

#include "PlayKitCNN.h"

namespace k7 {

using playkit::add;
using playkit::texel;

/// Negative ones times `slope`.
inline half4 prelu(half4 value, half4 slope) {
    return metal::select(value, value * slope, value < 0.0h);
}

/// The 2×2 output pixels of the input pixel `gid`: its color plus one element of each column of `channels` (R, G, B).
inline void write_x2(metal::texture2d<float, metal::access::write> output, metal::texture2d<float> MAIN, uint2 gid, metal::float3x4 channels) {
    const float4 main = MAIN.read(gid);
    for (uint i = 0; i < 4; i++) {
        const float3 color = float3(channels[0][i], channels[1][i], channels[2][i]);
        output.write(metal::saturate(main + float4(color, 0.0f)), 2 * gid + uint2(i & 1, i >> 1));
    }
}

}  // namespace k7
