// What the kernels share: mpv's texture reads. Each kernel writes one output pixel per thread at `gid`.
#pragma once

#include <metal_stdlib>

namespace a4k {

/// mpv's `NAME_texOff` on a texture of the output's size: the texel at an offset, clamped to the edge as mpv samples.
constexpr metal::sampler texel(metal::coord::pixel, metal::filter::nearest, metal::address::clamp_to_edge);

/// mpv's `NAME_tex(HOOKED_pos)`: `texture` at the output pixel's center, bilinear when the sizes differ.
inline float4 sample(metal::texture2d<float> texture, uint2 gid, metal::texture2d<float, metal::access::write> output) {
    constexpr metal::sampler linear(metal::filter::linear, metal::address::clamp_to_edge);
    const float2 size = float2(output.get_width(), output.get_height());
    return texture.sample(linear, (float2(gid) + 0.5f) / size, metal::level(0));
}

/// Clamp_Highlights' luma (BT.601 weights, as Anime4K).
inline float luma(float4 rgba) {
    return metal::dot(float4(0.299f, 0.587f, 0.114f, 0.0f), rgba);
}

}  // namespace a4k
