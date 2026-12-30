#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: the GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): the sources of Shared/scripts/rgb_goldens.py, those of luma_goldens.py in goldens/gray,
and what mpv_goldens.py does for each case. Cases:

- Each variant of Snapdragon GSR at 2x of 8 bits and more, at 1.5x, 3x, an odd size, of an odd source, of a tiny one, and
  at 2x with other parameters; at 3x also with the port's choice of texels.
- Each network at its scale of 8 and 16 bits and of an odd source, also in single precision; one of each model at other
  sizes and of tiny sources.
"""

import snapdragon_gsr  # First: it adds Shared/scripts to the path.

import luma_goldens
import mpv_goldens
import rgb_goldens
from rgb_goldens import ODD_SIZE, ODD_SOURCE, SIZE, TINY

GOLDENS = snapdragon_gsr.ROOT / "goldens"

# Of Snapdragon GSR: SHARP and ET.
PARAMETERS = {"sharp": (6, 2), "smooth": (1, 0)}


def scaled(size, scale):
    return tuple(round(n * scale) for n in size)


def edited(path, name, replacements):
    """The path of a copy with each (before, after, count) replaced, `count` times."""
    copy = path.with_stem(f"{path.stem}-{name}")
    text = path.read_text()
    for before, after, count in replacements:
        if text.count(before) != count:
            raise SystemExit(f"{path.name}: {before!r} not {count} times")
        text = text.replace(before, after)
    copy.write_text(text)
    return copy


def with_parameters(path, name, sharpness, threshold):
    return edited(path, name, [
        ("//!MAXIMUM 8.0\n2.0\n", f"//!MAXIMUM 8.0\n{sharpness:.1f}\n", 1),
        ("//!MAXIMUM 32.0\n8.0\n", f"//!MAXIMUM 32.0\n{threshold:.1f}\n", 1),
    ])


def with_tie_break(path):
    """With that of SGSR.metal, as at 3x mpv's rounding chooses the texels of most pixels."""
    return edited(path, "tie-break", [("+ vec2(-0.5, 0.5);", "+ vec2(-0.5, 0.5) + 1.0 / 1024.0;", 1)])


def in_single_precision(path):
    count = path.read_text().count("#define V4 f16vec4")
    return edited(path, "single", [("V4 f16vec4", "V4 vec4", count), ("M4 f16mat4", "M4 mat4", count), ("F float16_t", "F float", count)])


def make_sources():
    # Both name theirs alike.
    gray = GOLDENS / "gray"
    gray.mkdir(exist_ok=True)
    sources = {f"gray/{source}": value for source, value in luma_goldens.make_sources(gray).items()}
    return rgb_goldens.make_sources(GOLDENS) | sources


def cases():
    sgsr, networks = snapdragon_gsr.fetch()
    for variant, path in sgsr.items():
        eight, deep, odd, tiny = (("source-8bit", "source-16bit", "source-odd", "source-5x4") if variant == "RGB" else
                                  ("gray/source-8bit", "gray/source-10bit", "gray/source-odd", "gray/source-5x4"))
        yield f"{variant}-8bit-2x", eight, [path], scaled(SIZE, 2)
        yield f"{variant}-deep-2x", deep, [path], scaled(SIZE, 2)
        yield f"{variant}-8bit-1.5x", eight, [path], scaled(SIZE, 1.5)
        yield f"{variant}-deep-3x", deep, [path], scaled(SIZE, 3)
        yield f"{variant}-deep-3x-tie-break", deep, [with_tie_break(path)], scaled(SIZE, 3)
        yield f"{variant}-8bit-odd", eight, [path], ODD_SIZE
        yield f"{variant}-odd-2x", odd, [path], scaled(ODD_SOURCE, 2)
        yield f"{variant}-5x4", tiny, [path], scaled((5, 4), TINY[5, 4])
        for name, parameters in PARAMETERS.items():
            yield f"{variant}-8bit-{name}", eight, [with_parameters(path, name, *parameters)], scaled(SIZE, 2)
    for name, path in networks.items():
        scale = int(name[-1])
        yield f"{name}-8bit", "source-8bit", [path], scaled(SIZE, scale)
        yield f"{name}-16bit", "source-16bit", [path], scaled(SIZE, scale)
        yield f"{name}-odd", "source-odd", [path], scaled(ODD_SOURCE, scale)
        single = in_single_precision(path)
        yield f"{name}-8bit-single", "source-8bit", [single], scaled(SIZE, scale)
        yield f"{name}-odd-single", "source-odd", [single], scaled(ODD_SOURCE, scale)
    # Each with the scale that runs there.
    for name, scale in (("small_x2", 1.5), ("medium_x2", 1.5), ("small_x3", 2.5), ("medium_x4", 3.5)):
        yield f"{name}-8bit-{scale}x", "source-8bit", [networks[name]], scaled(SIZE, scale)
    for name in ("small_x3", "medium_x3"):
        yield f"{name}-8bit-odd", "source-8bit", [networks[name]], ODD_SIZE
    for name in ("small_x4", "medium_x4"):
        for size, scale in TINY.items():
            yield f"{name}-{size[0]}x{size[1]}", f"source-{size[0]}x{size[1]}", [networks[name]], scaled(size, scale)


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, make_sources, cases())
