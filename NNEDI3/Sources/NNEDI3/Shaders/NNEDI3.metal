// Derived from bjin/mpv-prescalers' nnedi3 shaders. SPDX-License-Identifier: GPL-3.0-or-later (see LICENSE)
#include <metal_stdlib>

#include "Kernels.h"
#include "Weights.h"

using namespace metal;

namespace {

/// The luma plane, its edges continued outside.
struct Plane {
    texture2d<float> luma;
    float multiplier;

    float read(int2 pixel) const {
        const int2 last = int2(luma.get_width(), luma.get_height()) - 1;
        return multiplier * luma.read(uint2(clamp(pixel, 0, last))).r;
    }
};

/// The plane of double height: its even rows are `luma`'s, and the odd ones `between`'s, which hold the band's.
struct TallPlane {
    texture2d<float> luma;
    texture2d<float> between;
    constant shared::Band &band;

    float read(int2 pixel) const {
        const int2 last = int2(luma.get_width(), 2 * luma.get_height()) - 1;
        const uint2 inside = uint2(clamp(pixel, 0, last));
        const uint2 source = uint2(inside.x, inside.y / 2);
        return inside.y % 2 == 0 ? band.multiplier * luma.read(source).r : between.read(source - uint2(0, band.origin)).r;
    }
};

/// Halfway between `pixel` and the one below it.
template <int taps, int groups>
float below(Plane plane, int2 pixel, constant nnedi3::NeuronGroup<taps> (&neurons)[groups]) {
    float window[taps];
    for (int tap = 0; tap < taps; tap++) window[tap] = plane.read(pixel + int2(tap % 8 - 3, tap / 8 - taps / 16 + 1));
    return nnedi3::predict(window, neurons);
}

/// Halfway between a pixel and the one to its right, for the pixels of `rows` rows from `pixel` down: the same network, its
/// window turned.
template <int rows, typename AnyPlane, int taps, int groups>
array<float, rows> right(AnyPlane plane, int2 pixel, constant nnedi3::NeuronGroup<taps> (&neurons)[groups]) {
    float samples[rows + 7][taps / 8];
    for (int y = 0; y < rows + 7; y++) {
        for (int x = 0; x < taps / 8; x++) samples[y][x] = plane.read(pixel + int2(x - taps / 16 + 1, y - 3));
    }
    array<float, rows> result;
    for (int row = 0; row < rows; row++) {
        float window[taps];
        for (int tap = 0; tap < taps; tap++) window[tap] = samples[row + tap % 8][tap / 8];
        result[row] = nnedi3::predict(window, neurons);
    }
    return result;
}

using Input = texture2d<float>;
using Output = texture2d<float, access::write>;

// The kernels, a thread for each pixel of the luma. The first two double both sides, one after the other.

template <int taps, int groups>
void rows_between(constant shared::Band &band, Input luma, Output between, uint2 gid, constant nnedi3::NeuronGroup<taps> (&neurons)[groups]) {
    // The next kernel's windows reach 5 rows down from an odd row of the doubled picture: 2 of these.
    gid = band.place(gid, 2);
    between.write(below(Plane{luma, band.multiplier}, int2(band.pixel(gid)), neurons), gid);
}

template <int taps, int groups>
void both(constant shared::Band &band, Input luma, Input between, Output output, uint2 gid, constant nnedi3::NeuronGroup<taps> (&neurons)[groups]) {
    const uint2 first = uint2(1, 2) * band.pixel(band.place(gid, 0));
    const TallPlane plane = {luma, between, band};
    const array<float, 2> halfway = right<2>(plane, int2(first), neurons);
    for (uint row = 0; row < 2; row++) {
        const uint2 pixel = first + uint2(0, row);
        output.write(plane.read(int2(pixel)), pixel * uint2(2, 1));
        output.write(halfway[row], pixel * uint2(2, 1) + uint2(1, 0));
    }
}

template <int taps, int groups>
void height(constant shared::Band &band, Input luma, Output output, uint2 pixel, constant nnedi3::NeuronGroup<taps> (&neurons)[groups]) {
    const Plane plane = {luma, band.multiplier};
    output.write(plane.read(int2(pixel)), pixel * uint2(1, 2));
    output.write(below(plane, int2(pixel), neurons), pixel * uint2(1, 2) + uint2(0, 1));
}

template <int taps, int groups>
void width(constant shared::Band &band, Input luma, Output output, uint2 pixel, constant nnedi3::NeuronGroup<taps> (&neurons)[groups]) {
    const Plane plane = {luma, band.multiplier};
    output.write(plane.read(int2(pixel)), pixel * uint2(2, 1));
    output.write(right<1>(plane, int2(pixel), neurons)[0], pixel * uint2(2, 1) + uint2(1, 0));
}

}  // namespace

#define KERNEL [[kernel, max_total_threads_per_threadgroup(shared::group_limit)]] void
#define BAND constant shared::Band &band [[buffer(0)]]
#define THREAD uint2 gid [[thread_position_in_grid]]

#define NETWORK(name)                                                                                                 \
    KERNEL rows_between_##name(BAND, Input luma [[texture(0)]], Output between [[texture(1)]], THREAD) {              \
        rows_between(band, luma, between, gid, nnedi3::weights_##name);                                               \
    }                                                                                                                 \
    KERNEL both_##name(BAND, Input luma [[texture(0)]], Input between [[texture(1)]], Output output [[texture(2)]], THREAD) { \
        both(band, luma, between, output, gid, nnedi3::weights_##name);                                               \
    }                                                                                                                 \
    KERNEL height_##name(BAND, Input luma [[texture(0)]], Output output [[texture(1)]], THREAD) {                     \
        height(band, luma, output, gid, nnedi3::weights_##name);                                                      \
    }                                                                                                                 \
    KERNEL width_##name(BAND, Input luma [[texture(0)]], Output output [[texture(1)]], THREAD) {                      \
        width(band, luma, output, gid, nnedi3::weights_##name);                                                       \
    }

NETWORK(16_8x4)
NETWORK(32_8x4)
NETWORK(64_8x4)
NETWORK(128_8x4)
NETWORK(256_8x4)
NETWORK(16_8x6)
NETWORK(32_8x6)
NETWORK(64_8x6)
NETWORK(128_8x6)
NETWORK(256_8x6)
