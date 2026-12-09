// Anime4K_Clamp_Highlights (Anime4K v4.0.1, Copyright (c) 2019-2021 bloc97, MIT License; see LICENSE): the 5×5 maximum
// luma saved at `main` as STATSMAX, then at `pre-kernel` the picture's luma clamped to it, after the other shaders.
#include <metal_stdlib>

#include "Anime4K.h"

using namespace metal;

// The maximum luma of 5 texels across; the sampler's offsets must be constants.
kernel void anime4k_clamp_highlights_0(texture2d<float> HOOKED [[texture(0)]],
                                       texture2d<float, access::write> output [[texture(1)]],
                                       uint2 gid [[thread_position_in_grid]]) {
    const float2 p = float2(gid) + 0.5f;
    float m = 0.0f;
    m = max(a4k::luma(HOOKED.sample(a4k::texel, p, level(0), int2(-2, 0))), m);
    m = max(a4k::luma(HOOKED.sample(a4k::texel, p, level(0), int2(-1, 0))), m);
    m = max(a4k::luma(HOOKED.sample(a4k::texel, p, level(0), int2(0, 0))), m);
    m = max(a4k::luma(HOOKED.sample(a4k::texel, p, level(0), int2(1, 0))), m);
    m = max(a4k::luma(HOOKED.sample(a4k::texel, p, level(0), int2(2, 0))), m);
    output.write(float4(m, 0.0f, 0.0f, 0.0f), gid);
}

// Then of 5 down.
kernel void anime4k_clamp_highlights_1(texture2d<float> STATSMAX [[texture(0)]],
                                       texture2d<float, access::write> output [[texture(1)]],
                                       uint2 gid [[thread_position_in_grid]]) {
    const float2 p = float2(gid) + 0.5f;
    float m = 0.0f;
    m = max(STATSMAX.sample(a4k::texel, p, level(0), int2(0, -2)).x, m);
    m = max(STATSMAX.sample(a4k::texel, p, level(0), int2(0, -1)).x, m);
    m = max(STATSMAX.sample(a4k::texel, p, level(0), int2(0, 0)).x, m);
    m = max(STATSMAX.sample(a4k::texel, p, level(0), int2(0, 1)).x, m);
    m = max(STATSMAX.sample(a4k::texel, p, level(0), int2(0, 2)).x, m);
    output.write(float4(m, 0.0f, 0.0f, 0.0f), gid);
}

// STATSMAX is the source's size; the picture may be upscaled by now.
kernel void anime4k_clamp_highlights_2(texture2d<float> HOOKED [[texture(0)]],
                                       texture2d<float> STATSMAX [[texture(1)]],
                                       texture2d<float, access::write> output [[texture(2)]],
                                       uint2 gid [[thread_position_in_grid]]) {
    const float4 color = a4k::sample(HOOKED, gid, output);
    const float luma = a4k::luma(color);
    const float clamped = min(luma, a4k::sample(STATSMAX, gid, output).x);
    // As Anime4K: lowering R, G, B equally lowers luma by as much only because BT.709's Y'CbCr→R'G'B' rows have 1 for Y'.
    output.write(color - (luma - clamped), gid);
}
