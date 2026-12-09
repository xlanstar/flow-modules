// Anime4K_AutoDownscalePre_x2 and _x4 (Anime4K v4.0.1, public domain): the picture resized bilinearly to the
// output's size, or half of it, so that the next ×2 shader lands on the output.
#include <metal_stdlib>

#include "Anime4K.h"

using namespace metal;

kernel void anime4k_resample(texture2d<float> HOOKED [[texture(0)]],
                             texture2d<float, access::write> output [[texture(1)]],
                             uint2 gid [[thread_position_in_grid]]) {
    output.write(a4k::sample(HOOKED, gid, output), gid);
}
