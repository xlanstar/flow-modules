#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: Sirosky's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources of Shared/scripts/luma_goldens.py, and what Shared/scripts/mpv_goldens.py
does for each case. Cases: each model at 2x of 8 and 10 bits, 1.5x, 3x, an odd size, and of an odd source, by the
fragment and the compute shaders (_CMP), which differ at the picture's edges; and of tiny sources, by the latter. Those
run in 32 bits, as the fragment shaders do: mpv's own half precision is 56 dB off.
"""

import ani4k
import mpv_goldens
from luma_goldens import HEIGHT, ODD_SIZE, ODD_SOURCE, TINY, WIDTH, make_sources

GOLDENS = ani4k.ROOT / "goldens"


def in_32_bits(path):
    """A copy of the compute shaders that takes their branch for GPUs without half precision."""
    text = path.read_text()
    # A threadgroup of the last convolution's would then need more memory than Metal has.
    for original, changed, count in (
        ("#ifdef GL_EXT_shader_explicit_arithmetic_types_float16", "#if 0", 8), ("//!COMPUTE 16 16 16 16", "//!COMPUTE 8 8 8 8", 2)
    ):
        if text.count(original) != count:
            raise SystemExit(f"{path.name}: not {count} times {original}")
        text = text.replace(original, changed)
    copy = path.with_stem(f"{path.stem}_32")
    copy.write_text(text)
    return copy


def cases():
    fragment = ani4k.fetch()
    compute = {name: in_32_bits(path) for name, path in ani4k.fetch("_CMP").items()}
    for name in ani4k.MODELS:
        for suffix, path in (("", fragment[name]), ("_CMP", compute[name])):
            yield f"{name}{suffix}-8bit-2x", "source-8bit", [path], (WIDTH * 2, HEIGHT * 2)
            yield f"{name}{suffix}-10bit-2x", "source-10bit", [path], (WIDTH * 2, HEIGHT * 2)
            yield f"{name}{suffix}-8bit-1.5x", "source-8bit", [path], (WIDTH * 3 // 2, HEIGHT * 3 // 2)
            yield f"{name}{suffix}-10bit-3x", "source-10bit", [path], (WIDTH * 3, HEIGHT * 3)
            yield f"{name}{suffix}-8bit-odd", "source-8bit", [path], ODD_SIZE
            yield f"{name}{suffix}-odd-2x", "source-odd", [path], (ODD_SOURCE[0] * 2, ODD_SOURCE[1] * 2)
        for (width, height), scale in TINY.items():
            yield f"{name}_CMP-{width}x{height}", f"source-{width}x{height}", [compute[name]], (width * scale, height * scale)


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, lambda: make_sources(GOLDENS), cases())
