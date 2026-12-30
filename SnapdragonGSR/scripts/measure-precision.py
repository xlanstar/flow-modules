#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy"]
# ///
"""Prints how far mpv's own pictures are from QuickSRNet computed in 64 bits, which GoldenTests.swift and the README cite.

  scripts/measure-precision.py

Reads goldens/ (scripts/make-goldens.py), for each network the 8-bit source at its scale: "half" is mpv running the GLSL as
it is, "single" the GLSL in single precision. Needs uv (Homebrew).
"""

import numpy

import snapdragon_gsr  # First: it adds Shared/scripts to the path.

import playkit_cnn
from rgb_goldens import SIZE

GOLDENS = snapdragon_gsr.ROOT / "goldens"


def picture(name, kind, scale=1):
    """0-1, by row, column, and channel."""
    width, height = (n * scale for n in SIZE)
    return numpy.fromfile(GOLDENS / name, kind).reshape(height, width, 3) / numpy.iinfo(kind).max


def convolve(convolution, channels):
    """`channels` by channel, row, and column; 0 outside the picture."""
    _, height, width = channels.shape
    padded = numpy.pad(channels, ((0, 0), (1, 1), (1, 1)))
    result = numpy.array(convolution.bias)[:, None, None] + sum(
        numpy.tensordot(numpy.array(rows), padded[:, 1 + y:1 + y + height, 1 + x:1 + x + width], 1)
        for (x, y), rows in convolution.weights.items()
    )
    return result.clip(0, 1) if convolution.is_clamped else result


def compute(path, source):
    """The network's picture, as PixelShuffle describes it, and its scale."""
    convolutions, shuffle = playkit_cnn.parse(path)
    height, width, _ = source.shape
    channels = numpy.concatenate([source.transpose(2, 0, 1), numpy.ones((1, height, width))])
    for convolution in convolutions:
        channels = convolve(convolution, channels)
    scale = shuffle.scale
    colors = channels[:3 * scale**2].reshape(3, scale, scale, height, width).transpose(3, 1, 4, 2, 0)
    return colors.reshape(height * scale, width * scale, 3).clip(0, 1), scale


def psnr(a, b):
    return -10 * numpy.log10(numpy.mean((a - b) ** 2))


def main():
    source = picture("source-8bit.rgb24", numpy.dtype("u1"))
    for name, path in snapdragon_gsr.fetch()[1].items():
        exact, scale = compute(path, source)
        half, single = (picture(f"{name}-8bit{suffix}.rgb48", numpy.dtype("<u2"), scale) for suffix in ("", "-single"))
        print(f"{name}: half {psnr(half, exact):.2f} dB, single {psnr(single, exact):.2f} dB")


if __name__ == "__main__":
    main()
