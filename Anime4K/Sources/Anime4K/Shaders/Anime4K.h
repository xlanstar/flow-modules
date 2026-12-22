// What the kernels share: mpv's texture reads.
#pragma once

#include <metal_stdlib>

#include "Kernels.h"

namespace a4k {

using shared::add;

/// `sum + weights * value`
inline half4 add(half4 sum, metal::half3x4 weights, half3 value) {
    sum = metal::fma(weights[2], half4(value.z), sum);
    sum = metal::fma(weights[1], half4(value.y), sum);
    return metal::fma(weights[0], half4(value.x), sum);
}

/// `sum + weights * value`, rounded only when stored
inline float4 add(float4 sum, metal::half4x4 weights, half4 value) {
    sum = metal::fma(float4(weights[3]), float4(value.w), sum);
    sum = metal::fma(float4(weights[2]), float4(value.z), sum);
    sum = metal::fma(float4(weights[1]), float4(value.y), sum);
    return metal::fma(float4(weights[0]), float4(value.x), sum);
}

/// `sum + weights * value`, rounded only when stored
inline float4 add(float4 sum, metal::half3x4 weights, half3 value) {
    sum = metal::fma(float4(weights[2]), float4(value.z), sum);
    sum = metal::fma(float4(weights[1]), float4(value.y), sum);
    return metal::fma(float4(weights[0]), float4(value.x), sum);
}

/// mpv's `NAME_texOff` on a texture of the grid's size: the texel at an offset, clamped to the edge as mpv samples.
constexpr metal::sampler texel(metal::coord::pixel, metal::filter::nearest, metal::address::clamp_to_edge);

/// mpv's `NAME_tex(HOOKED_pos)`: `texture` at the output pixel's center, bilinear when the sizes differ.
inline float4 sample(metal::texture2d<float> texture, uint2 gid, metal::texture2d<float, metal::access::write> output) {
    constexpr metal::sampler linear(metal::filter::linear, metal::address::clamp_to_edge);
    const float2 size = float2(output.get_width(), output.get_height());
    return texture.sample(linear, (float2(gid) + 0.5f) / size, metal::level(0));
}

/// Depth-to-Space: the 2×2 output pixels of the input pixel `gid`, MAIN resized bilinearly plus one element of each
/// column of `channels` (R, G, B, A).
inline void write_x2(metal::texture2d<float, metal::access::write> output, metal::texture2d<float> MAIN, uint2 gid, metal::float4x4 channels) {
    constexpr metal::sampler linear(metal::coord::pixel, metal::filter::linear, metal::address::clamp_to_edge);
    for (uint i = 0; i < 4; i++) {
        const uint2 pixel = uint2(i & 1, i >> 1);
        const float4 main = MAIN.sample(linear, float2(gid) + 0.25f + 0.5f * float2(pixel), metal::level(0));
        output.write(main + float4(channels[0][i], channels[1][i], channels[2][i], channels[3][i]), 2 * gid + pixel);
    }
}

/// Clamp_Highlights' luma (BT.601 weights, as Anime4K).
inline float luma(float4 rgba) {
    return metal::dot(float4(0.299f, 0.587f, 0.114f, 0.0f), rgba);
}

}  // namespace a4k
