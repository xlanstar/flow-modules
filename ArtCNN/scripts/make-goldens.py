#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: ArtCNN's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources, and what Shared/scripts/mpv_goldens.py does for each case. The sources are
full-range 4:2:0 without color (.y4m), so that mpv's R, G, and B are the luma; <id>.luma is their luma plane, raw and
little-endian. Cases: each shader at 2x of 8 and 10 bits, and each quality at 1.5x, 3x, an odd size, and of an odd source.
"""

import array

import artcnn
import mpv_goldens

GOLDENS = artcnn.ROOT / "goldens"
WIDTH, HEIGHT = 384, 216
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
        # From black to white, where the shaders clamp. Not by ffmpeg, which converts between ranges unasked.
        black, white = min(gray), max(gray)
        sample = "B" if bits == 8 else "H"
        luma = array.array(sample, [round((value - black) / (white - black) * (2**bits - 1)) for value in gray]).tobytes()
        chroma = array.array(sample, [2**bits // 2] * (2 * ((width + 1) // 2) * ((height + 1) // 2))).tobytes()
        (GOLDENS / f"source-{name}.luma").write_bytes(luma)
        path = GOLDENS / f"source-{name}.y4m"
        header = f"YUV4MPEG2 W{width} H{height} F25:1 Ip A1:1 C420{'' if bits == 8 else f'p{bits}'} XCOLORRANGE=FULL\nFRAME\n"
        path.write_bytes(header.encode() + luma + chroma)
        sources[f"source-{name}"] = (path, (width, height))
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


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, make_sources, cases())
