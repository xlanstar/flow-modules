#!/usr/bin/env python3
"""Ports FSRCNNX's shaders to Metal: Sources/FSRCNNX/Shaders/<name>.metal for each and Sources/FSRCNNX/Catalog.swift.

  scripts/generate.py

Fails on anything but the pinned, machine-written GLSL's form, so a new release cannot be ported wrongly in silence.

mpv runs a pass for each texture it saves. These rules give the same result with fewer and smaller dispatches:

- Layer: consecutive passes that read the same texels become one kernel that writes several textures.
- Pointwise: the last mapping and the 1x1 convolution after it, which adds the features, become one kernel.
- Output: the last convolution writes the four pixels the aggregation takes from it.
- Gathers: the first layer reads LUMA four texels at a time.
- Pairs: a thread computes two rows, of 3x3 convolutions with Winograd's F(2, 3): of each column of texels four products
  with a matrix, not six.
- Bands: the kernels run on one band of the picture after another (`DispatchList`), so each computes the rows beyond the
  band's that later layers read of scratch textures: `margin`.

mpv computes in single precision and stores halves. Here the arithmetic is half precision, but for what a pair of rows
shares, whose rounding shows the most.
"""

import re

import fsrcnnx
from mpv_glsl import NUMBER, Pass, numbers
import msl
from msl import halves

SOURCES = fsrcnnx.ROOT / "Sources/FSRCNNX"

HEADERS = {
    fsrcnnx.IGV: "FSRCNNX 1.1 ({file}); do not edit.\n// FSRCNNX: Copyright (C) 2017-2021 igv, LGPL-3.0-or-later (see LICENSE).",
    fsrcnnx.HELPSEEKER: "FSRCNNX-Distort 1.2 ({file}); do not edit.\n"
                        "// By HelpSeeker, with the code of igv's FSRCNNX; the files carry no notice. Their repository: Copyright (c) 2016\n"
                        "// Drake Levy, MIT License. This port: LGPL-3.0-or-later (see LICENSE).",
}
INCLUDES = """#include <metal_stdlib>

#include "FSRCNNX.h"

using namespace metal;
"""

WHEN = re.compile(r"OUTPUT\.w LUMA\.w / ([\d.]+) > OUTPUT\.h LUMA\.h / \1 > \*")
BIAS = re.compile(r"vec4 res = vec4\(([^)]*)\);")
TERM = re.compile(r"res \+= (vec4|mat4|mat4x4)\(([^)]*)\) \* (float\()?(\w+)_texOff\((?:0|vec2\((-?\d),(-?\d)\))\)(\))?;")
RESIDUAL = re.compile(r"res \+= (\w+)_texOff\(0\);")
SLOPES = re.compile(r"res = max\(res, vec4\(0\.0\)\) \+ vec4\(([^)]*)\) \* min\(res, vec4\(0\.0\)\);")
AGGREGATION = [
    "vec4 hook()",
    "{",
    "vec2 fcoord = fract(SUBCONV1_pos * SUBCONV1_size);",
    "vec2 base = SUBCONV1_pos + (vec2(0.5) - fcoord) * SUBCONV1_pt;",
    "ivec2 index = ivec2(fcoord * vec2(2));",
    "vec4 res = SUBCONV1_tex(base);",
    "return vec4(res[index.x * 2 + index.y], 0, 0, 1);",
    "}",
]


class Convolution(Pass):
    """`bias` plus, for each `(texture, (x, y))` of `taps`, the weights times the texel's channels, column by column (LUMA
    has one); plus the texel of `residual`, if any; then, with `slopes`, the negative channels times those."""

    def __init__(self, text):
        super().__init__(text)
        self.taps = {}
        self.residual = None
        self.slopes = None
        start, brace, first, *lines, last, end = self.body
        if (start, brace, end) != ("vec4 hook()", "{", "}") or last not in ("return res;", "return vec4(res);") or not BIAS.fullmatch(first):
            self.unsupported("code")
        self.bias = self.values(BIAS.fullmatch(first)[1], 4)
        while lines and TERM.fullmatch(lines[0]):
            line = lines.pop(0)
            kind, weights, opening, texture, x, y, closing = TERM.fullmatch(line).groups()
            is_luma = texture == "LUMA"
            tap = (texture, (int(x or 0), int(y or 0)))
            if texture not in self.all("BIND") or tap in self.taps or len({is_luma, kind == "vec4", bool(opening), bool(closing)}) != 1:
                self.unsupported(line)
            self.taps[tap] = self.values(weights, 4 if is_luma else 16)
        if lines and RESIDUAL.fullmatch(lines[0]):
            self.residual = RESIDUAL.fullmatch(lines.pop(0))[1]
        if lines and SLOPES.fullmatch(lines[0]):
            self.slopes = self.values(SLOPES.fullmatch(lines.pop(0))[1], 4)
        if lines or not self.taps:
            self.unsupported(lines or "convolution")
        if self.inputs + [self.residual] * bool(self.residual) != self.all("BIND"):
            self.unsupported("//!BIND")

    @staticmethod
    def values(text, count):
        return [float(value) for value in numbers(text, count)]

    @property
    def inputs(self):
        return list(dict.fromkeys(texture for texture, _ in self.taps))

    @property
    def reach(self):
        """The texels around its own that it reads, of all in a square."""
        reach = max(max(offset) for _, offset in self.taps)
        around = range(-reach, reach + 1)
        if set(self.taps) != {(texture, (x, y)) for texture in self.inputs for x in around for y in around}:
            self.unsupported("texels")
        return reach


def parse(path):
    """The file's convolutions grouped into layers, and the scale it needs; checks every directive and line."""
    texts = ["//!HOOK" + text for text in path.read_text().split("//!HOOK")[1:]]
    layers = []
    for text in texts[:-1]:
        pass_ = Convolution(text)
        if layers and list(layers[-1][0].taps) == list(pass_.taps):
            layers[-1].append(pass_)
        else:
            layers.append([pass_])
    aggregation = Pass(texts[-1])
    passes = [pass_ for layer in layers for pass_ in layer]
    for pass_ in [*passes, aggregation]:
        size = ("LUMA.w 2 *", "LUMA.h 2 *") if pass_ is aggregation else (None, None)
        if (pass_.one("HOOK"), pass_.one("WIDTH"), pass_.one("HEIGHT")) != ("LUMA", *size) or pass_.one("WHEN") != passes[0].one("WHEN"):
            pass_.unsupported("directives")
    if aggregation.body != AGGREGATION or aggregation.all("BIND") != ["SUBCONV1"] or aggregation.save != "LUMA":
        aggregation.unsupported("code")
    features, *mappings, residuals, last = layers
    saved = [pass_.save for pass_ in features]
    forms = [(features, ["LUMA"], 2, False), *[(mapping, None, 1, True) for mapping in mappings], (residuals, None, 0, True), (last, None, 1, False)]
    previous = None
    for layer, inputs, reach, is_activated in forms:
        for pass_ in layer:
            if pass_.inputs != (inputs or previous) or pass_.reach != reach or bool(pass_.slopes) != is_activated:
                pass_.unsupported("place in the network")
        previous = [pass_.save for pass_ in layer]
    if [pass_.residual for pass_ in residuals] != saved or any(pass_.residual for layer in (features, *mappings, last) for pass_ in layer):
        residuals[0].unsupported("residuals")
    if previous != ["SUBCONV1"] or any(pass_.one("COMPONENTS") != "4" for pass_ in passes):
        last[0].unsupported("output")
    return layers, WHEN.fullmatch(passes[0].one("WHEN"))[1]


# How a thread's two rows take their parts of a column of texels, {0} at the top: a value, the variable of convolution {}
# that gets it, and its weights from those of the texel above, beside, and below.
STEPS = [
    ("{0} - {2}", "r{}_0", (1, 0, 0)), ("{3} - {1}", "r{}_1", (0, 0, 1)),
    ("{1} + {2}", "both{}", (0.5, 0.5, 0.5)), ("{2} - {1}", "difference{}", (0.5, -0.5, 0.5)),
]
# Of `gather`'s x, y, z, and w.
CORNERS = [(0, 1), (1, 1), (1, 0), (0, 0)]


class Kernel:
    """A kernel under construction, with two rows a thread. `textures`: its arguments in order, as (name, `texture2d`'s
    arguments, what Swift binds)."""

    def __init__(self, function, layers, margin):
        self.function = function
        self.description = ", ".join(pass_.description for layer in layers for pass_ in layer)
        self.margin = margin
        self.textures = []
        self.lines = [f"gid = band.place(gid, {margin}, 2);"]

    def bind(self, name, kind, source):
        self.textures.append((name, kind, source))

    def add(self, line):
        self.lines.append(line)

    def add_product(self, result, weights, value):
        """`weights`: columns of four."""
        kind = "half4" if len(weights) == 1 else f"half{len(weights)}x4"
        self.add(f"{result} = fsrcnnx::add({result}, {kind}({halves(sum(weights, []))}), {value});")

    def start(self, layer):
        for i, pass_ in enumerate(layer):
            self.add(f"half4 r{i}_0 = half4({halves(pass_.bias)}), r{i}_1 = r{i}_0;")

    def gather(self, layer):
        """The first layer, 5x5 texels of LUMA for each row."""
        self.start(layer)
        self.add("const float2 corner = float2(band.pixel(gid)) + 1.0f;")
        self.add("half4 t;")
        # The largest weights last.
        for x, columns in ((-2, 2), (1, 2), (0, 1)):
            for y in (-2, 2, 0):
                # Float: a 10-bit plane's samples may be small, and half would round them.
                self.add(f"t = half4(band.multiplier * LUMA.gather(fsrcnnx::texel, corner, int2({x}, {y})));")
                for i, pass_ in enumerate(layer):
                    for row in (0, 1):
                        taps = [("xyzw"[n], (x + dx, y + dy - row)) for n, (dx, dy) in enumerate(CORNERS) if dx < columns]
                        taps = [(channel, pass_.taps["LUMA", tap]) for channel, tap in taps if ("LUMA", tap) in pass_.taps]
                        swizzle = "".join(channel for channel, _ in taps)
                        self.add_product(f"r{i}_{row}", [weights for _, weights in taps], "t" if swizzle == "xyzw" else f"t.{swizzle}")

    def convolve(self, layer):
        """A layer of 3x3 texels."""
        self.start(layer)
        for i in range(len(layer)):
            self.add(f"float4 both{i} = 0.0f;")
            self.add(f"half4 difference{i} = 0.0h;")
        self.add("const float2 position = float2(gid) + 0.5f;")
        self.add("half4 t0, t1, t2, t3, t;")
        for texture in layer[0].inputs:
            for x in (-1, 1, 0):
                texels = [f"t{n}" for n in range(4)]
                for n, texel in enumerate(texels):
                    self.add(f"{texel} = {texture}.sample(fsrcnnx::texel, position, level(0), int2({x}, {n - 1}));")
                for value, result, scales in STEPS:
                    self.add(f"t = {value.format(*texels)};")
                    for i, pass_ in enumerate(layer):
                        taps = [pass_.taps[texture, (x, y)] for y in (-1, 0, 1)]
                        weights = [sum(a * b for a, b in zip(scales, tap)) for tap in zip(*taps)]
                        self.add_product(result.format(i), [weights[n:n + 4] for n in range(0, 16, 4)], "t")
        for i in range(len(layer)):
            self.add(f"r{i}_0 = half4(both{i} + float4(r{i}_0 + difference{i}));")
            self.add(f"r{i}_1 = half4(both{i} + float4(r{i}_1 - difference{i}));")

    def activate(self, layer, result):
        for i, pass_ in enumerate(layer):
            for row in (0, 1):
                self.add(f"{result}{i}_{row} = fsrcnnx::prelu({result}{i}_{row}, half4({halves(pass_.slopes)}));")

    def add_residuals(self, layer, previous):
        """The 1x1 convolution `layer` of the results of `previous`."""
        for i, pass_ in enumerate(layer):
            for row, place in enumerate(("gid", "below")):
                self.add(f"half4 s{i}_{row} = half4({halves(pass_.bias)}) + {pass_.residual}.read({place});")
                for n, input_ in enumerate(previous):
                    weights = pass_.taps[input_.save, (0, 0)]
                    self.add_product(f"s{i}_{row}", [weights[m:m + 4] for m in range(0, 16, 4)], f"r{n}_{row}")
        self.activate(layer, "s")

    def source(self):
        arguments = ["constant shared::Band &band [[buffer(0)]]"]
        arguments += [f"texture2d<{kind}> {name} [[texture({n})]]" for n, (name, kind, _) in enumerate(self.textures)]
        arguments.append("uint2 gid [[thread_position_in_grid]]")
        return f"// {self.description}\n{msl.function(f'{msl.KERNEL} {self.function}', arguments, self.lines)}"

    def catalog(self):
        textures = ", ".join(source for _, _, source in self.textures)
        return f"                Dispatch(function: \"{self.function}\", textures: [{textures}], margin: {self.margin}, rows: 2),"


def port(name, path):
    """The shader's MSL, and its entry in the catalog."""
    layers, minimum_scale = parse(path)
    features, *mappings, residuals, last = layers
    count = len(features)
    # Each kernel's layers. The features stay until the residuals; the others take turns in two sets of textures.
    steps = [[features], *[[mapping] for mapping in mappings[:-1]], [mappings[-1], residuals], [last]]
    slots = {"LUMA": ".input"}
    kernels = []
    for n, step in enumerate(steps):
        layer, *residual = step
        kernel = Kernel(f"{name.lower().replace('-', '_')}_{n}", step, margin=len(steps) - 1 - n)
        kernels.append(kernel)
        for texture in layer[0].inputs:
            kernel.bind(texture, "float" if texture == "LUMA" else "half", slots[texture])
        if n > 0:
            kernel.convolve(layer)
        else:
            kernel.gather(layer)
        if step is steps[-1]:
            kernel.bind("output", "half, access::write", ".output")
            for row in (0, 1):
                kernel.add(f"fsrcnnx::write_x2(output, band.pixel(gid + uint2(0, {row})), r0_{row});")
            break
        kernel.add("const uint2 below = gid + uint2(0, 1);")
        if layer[0].slopes:
            kernel.activate(layer, "r")
        for pass_ in residual[0] if residual else []:
            kernel.bind(pass_.residual, "half", slots[pass_.residual])
        if residual:
            kernel.add_residuals(residual[0], layer)
        first = 0 if n == 0 else count * (1 + (n - 1) % 2)
        for i, pass_ in enumerate(step[-1]):
            slots[pass_.save] = f".scratch({first + i})"
            kernel.bind(f"{pass_.save}_out", "half, access::write", slots[pass_.save])
            for row, place in enumerate(("gid", "below")):
                kernel.add(f"{pass_.save}_out.write({'s' if residual else 'r'}{i}_{row}, {place});")
    entry = [
        "        FSRCNNXShader(",
        f"            name: \"{name}\", model: \"{fsrcnnx.MODELS[name]}\", minimumScale: {float(minimum_scale)},",
        f"            scratchCount: {3 * count},",
        "            dispatches: [",
        *[kernel.catalog() for kernel in kernels],
        "            ]",
        "        ),",
    ]
    return "\n".join(kernel.source() for kernel in kernels), "\n".join(entry)


def main():
    entries = []
    for name, path in fsrcnnx.fetch().items():
        source, entry = port(name, path)
        release = fsrcnnx.HELPSEEKER if path.name in fsrcnnx.FILES[fsrcnnx.HELPSEEKER] else fsrcnnx.IGV
        header = f"// Generated by scripts/generate.py from {HEADERS[release].format(file=path.name)}\n{INCLUDES}"
        (SOURCES / f"Shaders/{name}.metal").write_text(f"{header}\n{source}")
        entries.append(entry)
    (SOURCES / "Catalog.swift").write_text("\n".join([
        "// Generated by scripts/generate.py from FSRCNNX 1.1 and FSRCNNX-Distort 1.2; do not edit.",
        "",
        "extension FSRCNNXShader {",
        "    /// In the parameter's order.",
        "    static let all: [FSRCNNXShader] = [",
        *entries,
        "    ]",
        "}",
        "",
    ]))


if __name__ == "__main__":
    main()
