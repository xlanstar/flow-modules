// Convolutions as products of matrices: pixels x channels in, times the weights of one tap, summed over the taps.
#pragma once
#include "DRBA.h"

// A SIMD group of 32 threads computes 16 pixels x 16 channels. More values per weight read than one thread can hold:
// 1.5 to 2 times as fast as a thread for each pixel.
constant int blockPixels = 16;
constant int blockChannels = 16;

/// The products of 16 pixels and 16 output channels, in quarters of 8 x 8.
struct BlockSum {
    simdgroup_matrix<half, 8, 8> quarters[4] = {
        simdgroup_matrix<half, 8, 8>(0.0h), simdgroup_matrix<half, 8, 8>(0.0h),
        simdgroup_matrix<half, 8, 8>(0.0h), simdgroup_matrix<half, 8, 8>(0.0h),
    };

    /// Adds `Channels` channels of 16 pixels, `stride` halves apart, times the next weights.
    template <int Channels>
    void add(device const half *pixels, int stride, thread device const half *&weights) {
        for (int channel = 0; channel < Channels; channel += 8) {
            simdgroup_matrix<half, 8, 8> upper, lower, left, right;
            simdgroup_load(upper, pixels + channel, stride);
            simdgroup_load(lower, pixels + channel + 8 * stride, stride);
            simdgroup_load(left, weights, blockChannels);
            simdgroup_load(right, weights + 8, blockChannels);
            simdgroup_multiply_accumulate(quarters[0], upper, left, quarters[0]);
            simdgroup_multiply_accumulate(quarters[1], upper, right, quarters[1]);
            simdgroup_multiply_accumulate(quarters[2], lower, left, quarters[2]);
            simdgroup_multiply_accumulate(quarters[3], lower, right, quarters[3]);
            weights += 8 * blockChannels;
        }
    }

    /// Rows of pixels.
    void store(threadgroup half *block) const thread {
        simdgroup_store(quarters[0], block, blockChannels);
        simdgroup_store(quarters[1], block + 8, blockChannels);
        simdgroup_store(quarters[2], block + 8 * blockChannels, blockChannels);
        simdgroup_store(quarters[3], block + 8 * blockChannels + 8, blockChannels);
    }
};
