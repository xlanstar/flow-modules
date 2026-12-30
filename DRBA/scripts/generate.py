#!/usr/bin/env python3
"""Writes the network's weights for the kernels: Sources/DRBA/Resources/v2_lite.weights.

  scripts/generate.py

The file, little-endian: "DRBA", its version, the number of layers, the offset of each from the file's start (all 32-bit),
padding to 32 bytes, and the layers in the order of `layers()`, in half precision. A layer is a bias for each output
channel, then for each 16 output channels and each tap, 8 x 16 weights for each 8 input channels. Shaders/Convolution.h
multiplies these matrices as they are; the channels it adds to fill them have zeros.

Reads the pickle without PyTorch, which CI does not have.
"""

import array
import collections
import pickle
import struct
import zipfile

import drba

OUTPUT = drba.ROOT / "Sources/DRBA/Resources/v2_lite.weights"
VERSION = 1
BLOCKS = 3
RESIDUALS = 8


class Tensor:
    def __init__(self, values, offset, shape, strides):
        self.values, self.offset, self.shape, self.strides = values, offset, shape, strides

    def __getitem__(self, index):
        return self.values[self.offset + sum(i * stride for i, stride in zip(index, self.strides))]


class Checkpoint(pickle.Unpickler):
    """A PyTorch state dict of float32 tensors, and nothing else."""

    def __init__(self, path):
        self.archive = zipfile.ZipFile(path)
        self.folder = next(name for name in self.archive.namelist() if name.endswith("/data.pkl"))[:-len("data.pkl")]
        super().__init__(self.archive.open(self.folder + "data.pkl"))

    def find_class(self, module, name):
        known = {
            ("collections", "OrderedDict"): collections.OrderedDict,
            ("torch", "FloatStorage"): "float32",
            ("torch._utils", "_rebuild_tensor_v2"): lambda values, offset, shape, strides, *_: Tensor(values, offset, shape, strides),
        }
        return known[module, name]

    def persistent_load(self, identifier):
        _, kind, key, _, count = identifier
        values = array.array("f", self.archive.read(f"{self.folder}data/{key}"))
        if kind != "float32" or len(values) != count:
            raise SystemExit(f"unexpected storage {identifier}")
        return values


def layer(bias, tap_weights, inputs, outputs, scales=None):
    """`tap_weights`: for each 16 `outputs`, a function (output, input) of each tap. `inputs`, `outputs`: the network's
    channel for each of the kernel's, `None` for zeros. `scales`: factor of each output."""
    scale = (lambda output: 1.0) if scales is None else (lambda output: scales[0, output, 0, 0])
    values = [0.0 if output is None else bias[output,] * scale(output) for output in outputs]
    for start, taps in zip(range(0, len(outputs), 16), tap_weights):
        group = [(output, None if output is None else scale(output)) for output in outputs[start:start + 16]]
        for weight in taps:
            for source in inputs:
                values += [0.0 if source is None or output is None else weight(output, source) * factor for output, factor in group]
    return struct.pack(f"<{len(values)}e", *values)


def convolution(weights, name, inputs=None, scales=None):
    weight, bias = weights[f"{name}.weight"], weights[f"{name}.bias"]
    outputs, count, height, width = weight.shape
    if (height, width) != (3, 3) or outputs % 16:
        raise SystemExit(f"{name}: unexpected shape {weight.shape}")
    taps = [lambda output, source, y=y, x=x: weight[output, source, y, x] for y in range(3) for x in range(3)]
    inputs = inputs or list(range(count))
    if sorted(source for source in inputs if source is not None) != list(range(count)):
        raise SystemExit(f"{name}: not its {count} channels")
    return layer(bias, [taps] * (outputs // 16), inputs, list(range(outputs)), scales)


def transposed(weights, name, outputs):
    """The groups of `outputs` for the output pixels at even and odd x and y, as each is reached by its own 2 x 2 taps."""
    weight, bias = weights[f"{name}.weight"], weights[f"{name}.bias"]
    if weight.shape[2:] != (4, 4):
        raise SystemExit(f"{name}: unexpected shape {weight.shape}")
    parities = [(3, 1), (2, 0)]
    groups = [[lambda output, source, y=y, x=x: weight[source, output, y, x] for y in parities[odd_y] for x in parities[odd_x]]
              for odd_y in range(2) for odd_x in range(2) for _ in range(len(outputs) // 16)]
    # The bias of the outputs once, and their weights for each parity.
    count = len(outputs) * 2
    data = layer(bias, groups, list(range(weight.shape[0])), outputs * 4)
    return data[:count] + data[4 * count:]


def layers(weights):
    """In the order FrameInterpolator.swift reads them."""
    yield convolution(weights, "encode.cnn0", [0, 1, 2] + [None] * 5)
    yield convolution(weights, "encode.cnn1")
    yield convolution(weights, "encode.cnn2")
    yield transposed(weights, "encode.cnn3", list(range(16)))
    pictures, features = [[0, 1, 2], [3, 4, 5], [6, 7, 8]], list(range(9, 57))
    for block in range(BLOCKS):
        name = f"block{block}"
        # As Shaders/Output.metal writes them: the pictures, each with another channel.
        if block == 0:
            rest = pictures[0] + [57] + pictures[1] + [None] + pictures[2] + [None] + [None] * 4
        else:
            warped, time, mask, feature, flow = list(range(57, 95)), 95, 96, list(range(97, 105)), list(range(105, 109))
            rest = (pictures[0] + [time] + pictures[1] + [mask] + pictures[2] + [None]
                    + warped[:3] + [None] + warped[3:6] + [None] + warped[6:] + feature + flow)
        yield convolution(weights, f"{name}.conv0.0.0", features + rest)
        yield convolution(weights, f"{name}.conv0.1.0")
        for index in range(RESIDUALS):
            yield convolution(weights, f"{name}.convblock.{index}.conv", scales=weights[f"{name}.convblock.{index}.beta"])
        # Channels before the pixel shuffle: four for each after it. The last block's feature is not used.
        flow, mask, feature = [0, 1, 2, 3], [4, None, None, None], list(range(5, 13))
        shuffled = flow + feature + mask if block < BLOCKS - 1 else flow + mask
        yield transposed(weights, f"{name}.lastconv.0", [None if channel is None else 4 * channel + pixel for pixel in range(4) for channel in shuffled])


def main():
    path = drba.fetch(drba.WEIGHTS)["weights/v2_lite.pkl"]
    data = list(layers(Checkpoint(path).load()))
    header = 12 + 4 * len(data)
    offset = (header + 31) // 32 * 32
    padding = bytes(offset - header)
    offsets = []
    for layer_data in data:
        offsets.append(offset)
        offset += len(layer_data)
    OUTPUT.parent.mkdir(exist_ok=True)
    OUTPUT.write_bytes(b"DRBA" + struct.pack(f"<{2 + len(offsets)}I", VERSION, len(offsets), *offsets) + padding + b"".join(data))


if __name__ == "__main__":
    main()
