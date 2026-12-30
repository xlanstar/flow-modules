#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: FSRCNNX's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources of Shared/scripts/luma_goldens.py, and what Shared/scripts/mpv_goldens.py
does for each case. Cases: each shader at 2x of 8 and 10 bits, and one of each quality at 1.5x, 3x, an odd size, of an odd
source, and of tiny ones.
"""

import fsrcnnx
import mpv_goldens
from luma_goldens import HEIGHT, ODD_SIZE, ODD_SOURCE, TINY, WIDTH, make_sources

GOLDENS = fsrcnnx.ROOT / "goldens"


def cases():
    paths = fsrcnnx.fetch()
    size = (WIDTH * 2, HEIGHT * 2)
    for name, path in paths.items():
        yield f"{name}-8bit-2x", "source-8bit", [path], size
        yield f"{name}-10bit-2x", "source-10bit", [path], size
    for name in ("x2_16-0-4-1", "x2_8-0-4-1"):
        yield f"{name}-8bit-1.5x", "source-8bit", [paths[name]], (WIDTH * 3 // 2, HEIGHT * 3 // 2)
        yield f"{name}-10bit-3x", "source-10bit", [paths[name]], (WIDTH * 3, HEIGHT * 3)
        yield f"{name}-8bit-odd", "source-8bit", [paths[name]], ODD_SIZE
        yield f"{name}-odd-2x", "source-odd", [paths[name]], (ODD_SOURCE[0] * 2, ODD_SOURCE[1] * 2)
        for (width, height), scale in TINY.items():
            yield f"{name}-{width}x{height}", f"source-{width}x{height}", [paths[name]], (width * scale, height * scale)


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, lambda: make_sources(GOLDENS), cases())
