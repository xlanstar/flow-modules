// NNEDI3's network: the brightness of a point between two samples from a window of samples around it.
// Derived from bjin/mpv-prescalers' nnedi3 shaders. SPDX-License-Identifier: GPL-3.0-or-later (see LICENSE)
#pragma once

#include <metal_stdlib>

namespace nnedi3 {

/// Four neurons. Each has two sums of a window's samples, weighted: the first says how well it fits the window, the
/// second what it predicts there.
template <int taps>
struct NeuronGroup {
    half4 fit[taps];
    half4 value[taps];
    half4 fit_bias;
    half4 value_bias;
};

/// The point's brightness: a mean of the neurons' values, weighted by how well they fit. `window` is 4 or 6 rows of 8
/// samples, with the point in the middle: between the two samples it lies between, which are in different rows. The mean and
/// the deviation have 32 bits, as a flat window of a 10-bit plane needs; the normalized samples and the sums 16, which is
/// over twice as fast and 1 to 3 dB further from mpv, but for exp, which would overflow.
template <int taps, int groups>
inline float predict(thread const float (&window)[taps], constant NeuronGroup<taps> (&neurons)[groups]) {
    float mean = 0;
    for (int tap = 0; tap < taps; tap++) mean += window[tap];
    mean /= taps;
    float variance = 0;
    for (int tap = 0; tap < taps; tap++) variance += (window[tap] - mean) * (window[tap] - mean);
    variance /= taps;
    if (variance < 1.192092896e-7f) return metal::saturate(mean);

    // The GLSL leaves the mean in: a neuron's weights add up to 0, so it makes no difference but in rounding.
    const float scale = metal::rsqrt(variance);
    half samples[taps];
    for (int tap = 0; tap < taps; tap++) samples[tap] = half((window[tap] - mean) * scale);

    float fits = 0;
    float values = 0;
    for (int group = 0; group < groups; group++) {
        half4 fit = neurons[group].fit_bias;
#pragma unroll
        for (int tap = 0; tap < taps; tap++) fit = metal::fma(neurons[group].fit[tap], half4(samples[tap]), fit);
        half4 value = neurons[group].value_bias;
#pragma unroll
        for (int tap = 0; tap < taps; tap++) value = metal::fma(neurons[group].value[tap], half4(samples[tap]), value);
        const float4 weights = metal::exp(float4(fit));
        fits += metal::dot(weights, 1.0f);
        values += metal::dot(weights, float4(value / (1.0h + metal::abs(value))));
    }
    return metal::saturate(mean + 5.0f * values / fits * variance * scale);
}

}  // namespace nnedi3
