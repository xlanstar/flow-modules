// What the modules' generated kernels share.
#pragma once

#include <metal_stdlib>

namespace shared {

/// Twice the threads of a threadgroup: the SDK takes half of a pipeline's most. Small ones, as the GPU waits for the last at
/// each barrier.
constant int group_limit = 128;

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

    /// Moves `gid`, of a grid of the scratch textures' size, to its row; false past the last. `margin`: the rows beyond
    /// the band's that later kernels read.
    bool place(thread uint2 &gid, uint margin) const constant {
        gid.y += metal::max(uint(first), margin) - margin;
        return gid.y < metal::min(end + margin, uint(height));
    }

    /// The picture's pixel at a place in the scratch textures.
    uint2 pixel(uint2 gid) const constant { return gid + uint2(0, origin); }
};

}  // namespace shared
