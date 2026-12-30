// What the kernels that Shared/scripts/playkit_msl.py writes share. Each module's header takes it into its namespace.
#pragma once

#include <metal_stdlib>

#include "Kernels.h"

namespace playkit {

using shared::add;

/// `sum + weights * value`
inline half4 add(half4 sum, metal::half3x4 weights, half3 value) {
    sum = metal::fma(weights[2], half4(value.z), sum);
    sum = metal::fma(weights[1], half4(value.y), sum);
    return metal::fma(weights[0], half4(value.x), sum);
}

/// The same in single precision, which costs a fifth more time.
inline float4 add(float4 sum, metal::half4x4 weights, half4 value) {
    sum = metal::fma(float4(weights[3]), float4(value.w), sum);
    sum = metal::fma(float4(weights[2]), float4(value.z), sum);
    sum = metal::fma(float4(weights[1]), float4(value.y), sum);
    return metal::fma(float4(weights[0]), float4(value.x), sum);
}

inline float4 add(float4 sum, metal::half3x4 weights, half3 value) {
    sum = metal::fma(float4(weights[2]), float4(value.z), sum);
    sum = metal::fma(float4(weights[1]), float4(value.y), sum);
    return metal::fma(float4(weights[0]), float4(value.x), sum);
}

/// The texel at an offset, 0 outside the picture, as mpv's `texelFetch`.
constexpr metal::sampler texel(metal::coord::pixel, metal::filter::nearest, metal::address::clamp_to_zero);

}  // namespace playkit
