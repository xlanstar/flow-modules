// What the modules' generated kernels share.
#pragma once

#include <metal_stdlib>

namespace shared {

/// Twice the threads of a threadgroup: the SDK takes half of a pipeline's most. Small ones, as at each barrier the GPU
/// waits for the last.
constant int group_limit = 256;

/// The horizontal band of the picture a kernel runs on, as rows of the scratch textures: row 0 is the picture's `origin`,
/// and those from `first` to `end` belong to the band. `DispatchList` writes it.
struct Band {
    ushort origin;
    ushort first;
    ushort end;
    /// Of the scratch textures.
    ushort height;
    /// `Metal4NodeTexture.multiplier` of the input.
    float multiplier;

    /// Moves `gid`, of a grid with a thread for each `rows` rows, to its first row; false past the last. `margin`: the
    /// rows beyond the band's that later kernels read.
    bool place(thread uint2 &gid, uint margin, uint rows = 1) const constant {
        // From an even row on: pairs of rows are the same for every number of bands.
        gid.y = rows * gid.y + (metal::max(uint(first), margin) - margin) / 2 * 2;
        return gid.y < metal::min(end + margin, uint(height));
    }

    /// The picture's pixel at a place in the scratch textures.
    uint2 pixel(uint2 gid) const constant { return gid + uint2(0, origin); }
};

// Chains of fma: an operation less per channel than a product and a sum, and fewer registers.

// Not a template with a loop: ArtCNN took 19% longer.

/// `sum + weights * value`
inline half4 add(half4 sum, metal::half4x4 weights, half4 value) {
    sum = metal::fma(weights[3], half4(value.w), sum);
    sum = metal::fma(weights[2], half4(value.z), sum);
    sum = metal::fma(weights[1], half4(value.y), sum);
    return metal::fma(weights[0], half4(value.x), sum);
}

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

/// `sum + weights * value`
inline half4 add(half4 sum, half4 weights, half value) {
    return metal::fma(weights, half4(value), sum);
}

}  // namespace shared
