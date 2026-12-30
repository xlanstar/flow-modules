#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: k7_modernAnime's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources of Shared/scripts/rgb_goldens.py, and what mpv_goldens.py does for each
case. Cases: each variant at 2x of 8 and 16 bits, at 1.5x, 3x, an odd size, of an odd source, and of tiny ones.
"""

import k7anime
import mpv_goldens
import rgb_goldens
from rgb_goldens import ODD_SIZE, ODD_SOURCE, SIZE, TINY

GOLDENS = k7anime.ROOT / "goldens"


def cases():
    (width, height), (odd_width, odd_height) = SIZE, ODD_SOURCE
    for variant, path in k7anime.fetch().items():
        yield f"{variant}-8bit-2x", "source-8bit", [path], (width * 2, height * 2)
        yield f"{variant}-16bit-2x", "source-16bit", [path], (width * 2, height * 2)
        yield f"{variant}-8bit-1.5x", "source-8bit", [path], (width * 3 // 2, height * 3 // 2)
        yield f"{variant}-16bit-3x", "source-16bit", [path], (width * 3, height * 3)
        yield f"{variant}-8bit-odd", "source-8bit", [path], ODD_SIZE
        yield f"{variant}-odd-2x", "source-odd", [path], (odd_width * 2, odd_height * 2)
        for (tiny_width, tiny_height), scale in TINY.items():
            yield f"{variant}-{tiny_width}x{tiny_height}", f"source-{tiny_width}x{tiny_height}", [path], (tiny_width * scale, tiny_height * scale)


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, lambda: rgb_goldens.make_sources(GOLDENS), cases())
