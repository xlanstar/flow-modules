#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: Anime4K's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): source.png, a test picture, its raw RGB24 (.rgb24), and what Shared/scripts/mpv_goldens.py
does for each case. Cases: each shader alone at an output size it runs at, and each official mode at 1x, 1.5x, 2x, 3x,
and 4x (1.5x and 3x run AutoDownscalePre), and one at an odd size. Of a gray source, as ArtCNN takes only luma: ArtCNN
alone, and with a mode after it, at 3x, where NATIVE is what ArtCNN doubled.
"""

import sys

import anime4k
import mpv_goldens

sys.path.insert(0, str(anime4k.ROOT.parent / "ArtCNN/scripts"))
import artcnn  # noqa: E402

GOLDENS = anime4k.ROOT / "goldens"
WIDTH, HEIGHT = 384, 216
# Sharp synthetic edges and text beside fractal detail; mpv windows under about 208 pixels high get letterboxed.
SOURCE_FILTER = f"testsrc2=s={WIDTH // 2}x{HEIGHT}[a];mandelbrot=s={WIDTH // 2}x{HEIGHT}[b];[a][b]hstack,format=rgb24"

SCALES = [1, 1.5, 2, 3, 4]
# Both axes odd at the source's aspect: AutoDownscalePre_x4 rounds half of it, and mpv scales the last ×2 to it.
ODD_SIZE = (1019, 573)


def make_sources():
    source = GOLDENS / "source.png"
    mpv_goldens.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", SOURCE_FILTER, "-frames:v", "1", str(source)])
    mpv_goldens.raw(source, GOLDENS / "source.rgb24", "rgb24", (WIDTH, HEIGHT))
    green = (GOLDENS / "source.rgb24").read_bytes()[1::3]
    mpv_goldens.write_gray(GOLDENS / "source-gray.y4m", green, (WIDTH, HEIGHT))
    return {name: (GOLDENS / file, (WIDTH, HEIGHT)) for name, file in (("source", "source.png"), ("source-gray", "source-gray.y4m"))}


def shader_scale(name):
    if "Upscale" in name:
        return 2
    return {"AutoDownscalePre_x2": 1.5, "AutoDownscalePre_x4": 3}.get(name, 1)


def scaled(scale):
    return round(WIDTH * scale), round(HEIGHT * scale)


def cases():
    paths = anime4k.fetch()
    for shader, path in paths.items():
        yield f"shader-{shader}", "source", [path], scaled(shader_scale(shader))
    for (mode, quality), shaders in anime4k.MODES.items():
        for scale in SCALES:
            yield f"mode-{mode}-{quality}-{scale:g}x", "source", [paths[shader] for shader in shaders], scaled(scale)
    yield "mode-A+A-HQ-odd", "source", [paths[shader] for shader in anime4k.MODES["A+A", "HQ"]], ODD_SIZE
    doubler = artcnn.fetch()["C4F16"]
    yield "artcnn", "source-gray", [doubler], scaled(2)
    for quality in ("HQ", "Fast"):
        yield f"artcnn-mode-A-{quality}-3x", "source-gray", [doubler, *(paths[shader] for shader in anime4k.MODES["A", quality])], scaled(3)


if __name__ == "__main__":
    mpv_goldens.make(GOLDENS, __doc__, make_sources, cases())
