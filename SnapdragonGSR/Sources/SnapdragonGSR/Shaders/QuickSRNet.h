// What the generated kernels of QuickSRNet share.
#pragma once

#include <metal_stdlib>

#include "PlayKitCNN.h"

namespace quicksrnet {

using playkit::add;
using playkit::texel;

/// The scale×scale output pixels of the input pixel `gid`, with its alpha. `results` holds the R of each, row by row, then
/// their G, and their B.
template <uint scale, size_t count>
inline void write(metal::texture2d<float, metal::access::write> output, metal::texture2d<float> MAIN, uint2 gid, metal::array<float4, count> results) {
    constexpr uint pixels = scale * scale;
    const float alpha = MAIN.read(gid).a;
    for (uint i = 0; i < pixels; i++) {
        const uint3 channel = i + pixels * uint3(0, 1, 2);
        const float3 color = float3(results[channel.r / 4][channel.r % 4], results[channel.g / 4][channel.g % 4], results[channel.b / 4][channel.b % 4]);
        output.write(metal::saturate(float4(color, alpha)), scale * gid + uint2(i % scale, i / scale));
    }
}

}  // namespace quicksrnet
