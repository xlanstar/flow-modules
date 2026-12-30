#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: NNEDI3's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources, and what Shared/scripts/mpv_goldens.py does for each case. The sources are
full-range 4:2:0 without color (.y4m), so that mpv's R, G, and B are the luma; <id>.luma is their luma plane, raw and
little-endian.

The shaders move the picture by half an output pixel, which mpv's scaler undoes: a blend of neighbors, which would hide
differences. So the cases of the doubled picture itself, "2x" and the tiny ones, end with a pass that moves it back.
"aligned", "1.5x", and "3x" leave it to the scaler, as do "wide" and "tall", whose pixels are not square, so that only one
side is doubled.
"""

import array
import random

import nnedi3  # first: it finds the modules in Shared/scripts
import mpv_goldens

GOLDENS = nnedi3.ROOT / "goldens"
WIDTH, HEIGHT = 384, 216
# mpv's window is at least 258 pixels wide, so these narrow ones are high.
TINY = [(1, 1), (2, 1), (1, 2), (5, 4)]
# Both axes odd.
ODD = (387, 219)
# The pixel aspect ratio, and the output's size: over sqrt(2) times one side only.
ANAMORPHIC = {"wide": ("4:3", (640, 270)), "tall": ("3:4", (480, 360))}

MOVE_BACK = """//!DESC undo the offset
//!HOOK LUMA
//!BIND HOOKED
//!OFFSET 0.5 0.5
vec4 hook() { return HOOKED_texOff(0); }
"""

# With --scale=bilinear, libplacebo (7.387) samples the doubled picture in the pass that merges the planes, rounded to whole
# pixels, and drops the rest of the offset (pass_scale_main, "free sampling"); not with a pass before the scaler.
KEEP_OFFSET = """//!DESC keep the offset
//!HOOK PREKERNEL
//!BIND HOOKED
vec4 hook() { return HOOKED_texOff(0); }
"""


def make_sources():
    sources = {}
    pictures = [("8bit", 8, (WIDTH, HEIGHT), None), ("10bit", 10, (WIDTH, HEIGHT), None), ("odd", 8, ODD, None)]
    pictures += [(name, 8, (WIDTH, HEIGHT), aspect) for name, (aspect, _) in ANAMORPHIC.items()]
    for name, bits, (width, height), aspect in pictures:
        # Sharp synthetic edges and text beside fractal detail, scaled down so that it uses all 10 bits.
        left = width // 2
        picture = (f"testsrc2=s={width}x{height},crop={left}:{height}:0:0:exact=1,format=gray16le[a];"
                   f"mandelbrot=s={2 * (width - left)}x{2 * height},format=gray16le,scale={width - left}:{height}:flags=area[b];"
                   "[a][b]hstack,format=gray16le")
        gray = array.array("H", mpv_goldens.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", picture, "-frames:v", "1", "-f", "rawvideo", "-"]))
        # From black to white, where the shaders clamp.
        black, white = min(gray), max(gray)
        path = GOLDENS / f"source-{name}.y4m"
        mpv_goldens.write_gray(path, [round((value - black) / (white - black) * (2**bits - 1)) for value in gray], (width, height), bits)
        if aspect:
            path.write_bytes(path.read_bytes().replace(b" A1:1 ", f" A{aspect} ".encode(), 1))
        sources[path.stem] = (path, (width, height))
    for width, height in TINY:
        path = GOLDENS / f"source-{width}x{height}.y4m"
        noise = random.Random(1)
        mpv_goldens.write_gray(path, [noise.randrange(256) for _ in range(width * height)], (width, height))
        sources[path.stem] = (path, (width, height))
    return sources


def cases():
    nnedi3.CACHE.mkdir(exist_ok=True)
    move_back, keep_offset = nnedi3.CACHE / "move-back.glsl", nnedi3.CACHE / "keep-offset.glsl"
    move_back.write_text(MOVE_BACK)
    keep_offset.write_text(KEEP_OFFSET)
    for (neurons, window), path in nnedi3.fetch_shaders().items():
        name = f"{neurons}-{window}"
        double = (WIDTH * 2, HEIGHT * 2)
        yield f"{name}-8bit-2x", "source-8bit", [path, move_back], double
        yield f"{name}-10bit-2x", "source-10bit", [path, move_back], double
        if neurons != 32:
            continue
        yield f"{name}-odd-2x", "source-odd", [path, move_back], (ODD[0] * 2, ODD[1] * 2)
        for width, height in TINY:
            yield f"{name}-{width}x{height}", f"source-{width}x{height}", [path, move_back], (width * 320, height * 320)
        yield f"{name}-8bit-aligned", "source-8bit", [path, keep_offset], double
        yield f"{name}-8bit-1.5x", "source-8bit", [path, keep_offset], (WIDTH * 3 // 2, HEIGHT * 3 // 2)
        yield f"{name}-10bit-3x", "source-10bit", [path, keep_offset], (WIDTH * 3, HEIGHT * 3)
        for side, (_, size) in ANAMORPHIC.items():
            yield f"{name}-{side}", f"source-{side}", [path, keep_offset], size


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, make_sources, cases())
