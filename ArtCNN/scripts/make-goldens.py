#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: ArtCNN's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources, and what Shared/scripts/mpv_goldens.py does for each case. The sources are
full-range 4:2:0 without color (.y4m), so that mpv's R, G, and B are the luma; <id>.luma is their luma plane, raw and
little-endian. Cases: each shader at 2x of 8 and 10 bits, and each quality at 1.5x, 3x, an odd size, of an odd source, and of tiny
ones.
"""

import array
import random

import artcnn
import mpv_goldens

GOLDENS = artcnn.ROOT / "goldens"
WIDTH, HEIGHT = 384, 216
# So small that a pixel is at several edges; mpv's window is at least 258 pixels wide, so it scales them up.
TINY = {(1, 1): 320, (2, 1): 320, (1, 2): 320, (5, 4): 64}
# Both axes odd, the output at the source's aspect.
ODD_SOURCE = (387, 219)
ODD_SIZE = (1019, 573)


def make_sources():
    sources = {}
    for name, bits, (width, height) in (("8bit", 8, (WIDTH, HEIGHT)), ("10bit", 10, (WIDTH, HEIGHT)), ("odd", 8, ODD_SOURCE)):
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
        sources[f"source-{name}"] = (path, (width, height))
    for width, height in TINY:
        path = GOLDENS / f"source-{width}x{height}.y4m"
        noise = random.Random(1)
        mpv_goldens.write_gray(path, [noise.randrange(256) for _ in range(width * height)], (width, height))
        sources[path.stem] = (path, (width, height))
    return sources


def cases():
    paths = artcnn.fetch()
    size = (WIDTH * 2, HEIGHT * 2)
    for name, path in paths.items():
        yield f"{name}-8bit-2x", "source-8bit", [path], size
        yield f"{name}-10bit-2x", "source-10bit", [path], size
    for name in artcnn.QUALITIES:
        yield f"{name}-8bit-1.5x", "source-8bit", [paths[name]], (WIDTH * 3 // 2, HEIGHT * 3 // 2)
        yield f"{name}-10bit-3x", "source-10bit", [paths[name]], (WIDTH * 3, HEIGHT * 3)
        yield f"{name}-8bit-odd", "source-8bit", [paths[name]], ODD_SIZE
        yield f"{name}-odd-2x", "source-odd", [paths[name]], (ODD_SOURCE[0] * 2, ODD_SOURCE[1] * 2)
        for (width, height), scale in TINY.items():
            yield f"{name}-{width}x{height}", f"source-{width}x{height}", [paths[name]], (width * scale, height * scale)


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, make_sources, cases())
