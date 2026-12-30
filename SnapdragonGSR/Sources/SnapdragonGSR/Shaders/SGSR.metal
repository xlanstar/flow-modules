// Snapdragon GSR 1 with edge direction, after QCOM_SGSR_RT.glsl and QCOM_SGSR_luma_RT.glsl of mpv_PlayKit 0b844fb.
// Copyright (c) 2025, Qualcomm Innovation Center, Inc. All rights reserved. BSD 3-Clause License (see LICENSE).
#include <metal_stdlib>

using namespace metal;

namespace sgsr {

/// `SGSRUniforms` in SGSRNode.swift.
struct Uniforms {
    float sharpness;
    /// Of 1.
    float threshold;
    /// `Metal4NodeTexture.multiplier` of the input.
    float multiplier;
};

/// The weighted sum of four texels, and of their weights: Lanczos with two lobes, approximated by (x - 1)(x - 4)³ of the
/// squared distance x, which is shorter along the edge the stronger the texel stands out. `dx` and `dy`: from the texels.
half2 weigh(half4 dx, half4 dy, half4 texels, half contrast, half2 direction) {
    const half4 across = dx * direction.y + dy * direction.x;
    // The original squares `contrast` alone, which overflows half precision.
    const half4 strength = texels * contrast;
    const half4 x = dx * dx + dy * dy + across * across * (saturate(strength * strength) * 0.7h - 1.0h);
    const half4 a = x - 4.0h;
    const half4 weights = (x - 1.0h) * a * (a * a);
    return half2(dot(weights, texels), dot(weights, half4(1.0h)));
}

constexpr sampler bilinear(coord::normalized, filter::linear, address::clamp_to_edge);

/// In texels. At 3x every third pixel is at a texel's center, where the texel to the left and this one are as near, and
/// rounding would choose between them.
constant float tie_break = 1.0f / 1024.0f;

/// The four texels around `position` of the luma plane, else of G: counterclockwise from the bottom left.
template <bool is_luma>
half4 gather(texture2d<half> input, float2 position) {
    return is_luma ? input.gather(bilinear, position, int2(0), component::x) : input.gather(bilinear, position, int2(0), component::y);
}

/// The output's pixel: the input's, bilinear, plus what sharpens luma, or G, on all channels alike.
template <bool is_luma>
half4 upscale(texture2d<half> input, uint2 gid, float2 output_size, half sharpness, half threshold, half multiplier) {
    const float2 size = float2(input.get_width(), input.get_height());
    const float2 position = (float2(gid) + 0.5f) / output_size;

    half4 color = input.sample(bilinear, position, level(0));
    color.rgb *= multiplier;

    // The corner at the bottom left of the texel above left of the position, where it gathers columns -1 and 0 of rows 0 and
    // 1, counted from that texel.
    const float2 place = position * size + float2(-0.5f, 0.5f) + tie_break;
    const float2 corner = floor(place);
    const half2 offset = half2(place - corner);
    half4 left = gather<is_luma>(input, corner / size) * multiplier;
    const half center = is_luma ? color.r : color.g;
    if (abs(left.z - left.y) + abs(center - left.y) + abs(center - left.z) <= threshold) { return color; }

    half4 right = gather<is_luma>(input, (corner + float2(2.0f, 0.0f)) / size) * multiplier;
    half4 outer = half4(
        gather<is_luma>(input, (corner + float2(1.0f, -1.0f)) / size).wz,
        gather<is_luma>(input, (corner + float2(1.0f, 1.0f)) / size).yx
    ) * multiplier;
    const half mean = (left.y + left.z + right.x + right.w) * 0.25h;
    left -= mean;
    right -= mean;
    outer -= mean;

    const half sum = dot(abs(left) + abs(right) + abs(outer), half4(1.0h));
    // A sum below a quarter of a step of 8 bits, as at a threshold of 0, would overflow.
    const half contrast = 10.14185h / max(sum, 0.001h);

    // Along the edge, from the differences between the inner texels on the diagonals.
    const half falling = right.x - left.z;
    const half rising = right.w - left.y;
    const float2 gradient = float2(falling + rising, falling - rising);
    const half2 direction = half2(gradient * rsqrt(dot(gradient, gradient) + 3.07574e-5f));

    const half2 sums = weigh(offset.x + half4(0, -1, -1, 0), offset.y + half4(1, 1, -2, -2), outer, contrast, direction)
        + weigh(offset.x + half4(1, 0, 0, 1), offset.y + half4(-1, -1, 0, 0), left, contrast, direction)
        + weigh(offset.x + half4(-1, -2, -2, -1), offset.y + half4(-1, -1, 0, 0), right, contrast, direction);
    const half4 inner = half4(left.yz, right.xw);
    const half2 bounds = half2(min(min(inner.x, inner.y), min(inner.z, inner.w)), max(max(inner.x, inner.y), max(inner.z, inner.w)));
    const half sharpened = clamp(sharpness * (sums.x / sums.y), bounds.x, bounds.y);
    const half most = 23.0h / 255.0h;
    color.rgb = saturate(color.rgb + clamp(sharpened - (center - mean), -most, most));
    return color;
}

template <bool is_luma>
void write_upscaled(texture2d<half> input, texture2d<half, access::write> output, constant Uniforms &uniforms, uint2 gid) {
    const float2 size = float2(output.get_width(), output.get_height());
    if (any(float2(gid) >= size)) { return; }
    output.write(upscale<is_luma>(input, gid, size, half(uniforms.sharpness), half(uniforms.threshold), half(uniforms.multiplier)), gid);
}

}  // namespace sgsr

/// Sharpens by G.
kernel void sgsr_rgb(texture2d<half> input [[texture(0)]], texture2d<half, access::write> output [[texture(1)]],
                     constant sgsr::Uniforms &uniforms [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    sgsr::write_upscaled<false>(input, output, uniforms, gid);
}

/// Of the luma plane.
kernel void sgsr_luma(texture2d<half> input [[texture(0)]], texture2d<half, access::write> output [[texture(1)]],
                      constant sgsr::Uniforms &uniforms [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    sgsr::write_upscaled<true>(input, output, uniforms, gid);
}
