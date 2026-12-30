// The buffers the kernels share. FrameInterpolator.swift lays them out and dispatches the kernels.
#pragma once
#include <metal_stdlib>

using namespace metal;

// A level is the padded picture at 1/16, 1/8, or 1/4 of its size (level 0, 1, and 2), half that for large pictures.
//
// Pixels are rows of `half4`, all channels of a pixel together. What a convolution reads has a border of one zero pixel
// that nothing writes: the padding of the network's convolutions.

/// A pixel of a source frame at a level: 16 features and R'G'B'.
constant int frameSlices = 5;
constant int featureSlices = 4;
/// A pixel of what a block computes: flow, 8 features, and the mask in x.
constant int outputSlices = 4;
/// A pixel of the last block's: flow, and the mask in x.
constant int finalSlices = 2;

/// Source frames kept, each in a slot: those one output needs.
constant int slotCount = 3;
/// Width and height of the pictures that cuts are found in.
constant int thumbnailSize = 32;

/// One output, as the CPU writes it: the three frames around it in time order, the middle one nearest.
struct Request {
    /// From 0.5 to 1.5; the frames are at 0, 1, and 2.
    float time;
    int slots[slotCount];
    /// The part of the picture that the blocks compute, in cells.
    int2 origin, size;
};

/// How a frame differs from the one before it.
struct Change {
    int isCut;
    /// Around the pixels of level 2 that differ, `last` excluded; `first` is beyond `last` if none does.
    int2 first, last;
};

/// The same after cuts.
struct Selection {
    float time;
    int slots[slotCount];
    /// The other frame of the interval the output is in: the first or the last.
    int outer;
    /// The interval has a cut or no change, so the output is the middle frame.
    int isHeld;
    int2 origin, size;
};

/// Pixels of level 2 that a cell, 4 x 4 pixels of level 0, is across.
constant int cellSize = 16;

/// A level, of which the blocks compute a part.
struct Extent {
    /// Of the part, and of the whole level.
    int2 size, frameSize;
    /// Pixels that a cell is across.
    int cell;
};

/// Index in a buffer with a border of the first `half4` of the pixel.
inline int pixelIndex(int2 pixel, int width, int slices) {
    return ((pixel.y + 1) * (width + 2) + pixel.x + 1) * slices;
}

/// The first `half4` of a slot's frame at a level of `size`.
inline device const half4 *frameInSlot(device const half4 *frames, int slot, int2 size) {
    return frames + slot * (size.x + 2) * (size.y + 2) * frameSlices;
}

inline half4 leakyReLU(half4 value) { return select(value * 0.2h, value, value > 0.0h); }
