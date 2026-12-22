// What the modules' generated kernels share.
#pragma once

#include <metal_stdlib>

namespace shared {

/// Twice the threads of a threadgroup: the SDK takes half of a pipeline's most. Small ones, as at each barrier the GPU
/// waits for the last.
constant int group_limit = 256;

/// The horizontal band of the picture a kernel runs on, as rows of the scratch textures: row 0 is the picture's `origin`,
/// and the band starts at `first`. `DispatchList` writes it, and dispatches the rows a kernel computes.
struct Band {
    uint origin;
    uint first;
    /// `Metal4NodeTexture.multiplier` of the input.
    float multiplier;

    /// The first of a thread's `rows` rows, of a kernel that starts `margin` rows above the band: `Band.rows` in Swift.
    uint2 place(uint2 gid, uint margin, uint rows = 1) const constant {
        return uint2(gid.x, rows * gid.y + (metal::max(first, margin) - margin) / 2 * 2);
    }

    /// The picture's pixel at a place in the scratch textures.
    uint2 pixel(uint2 gid) const constant { return gid + uint2(0, origin); }
};

/// `sum + weights * value`: a chain of fma has an operation less per channel than a product and a sum, and needs fewer
/// registers. Not a template with a loop: ArtCNN took 19% longer.
inline half4 add(half4 sum, metal::half4x4 weights, half4 value) {
    sum = metal::fma(weights[3], half4(value.w), sum);
    sum = metal::fma(weights[2], half4(value.z), sum);
    sum = metal::fma(weights[1], half4(value.y), sum);
    return metal::fma(weights[0], half4(value.x), sum);
}

}  // namespace shared
