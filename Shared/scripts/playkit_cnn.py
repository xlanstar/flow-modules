"""Parses the CNNs of mpv_PlayKit's converter: 3x3 convolutions as compute shaders, each of whose results is one texture
with `tile` texels for a pixel, and last a pass that shuffles channels to pixels. playkit_msl writes them in Metal.

Fails on anything but that machine-written form, so that nothing is ported wrongly in silence. A pass is compared with
the code this module writes for its shape, but for the converter's own variations: how a load spells its texel, and the
order of the lines between the biases and the results.
"""

import re

from mpv_glsl import Pass, numbers

# The 3x3 texels a convolution reads.
TAPS = [(x, y) for y in (-1, 0, 1) for x in (-1, 0, 1)]

SIZE = re.compile(r"HOOKED\.([wh]) ([0-9.]+) \*")
WHEN = re.compile(r"OUTPUT\.w HOOKED\.w ([0-9.]+) \* > OUTPUT\.h HOOKED\.h \1 \* > \*")
LOAD_TILE = re.compile(r"\* ivec2\((\d), (\d)\) \+ ivec2\(")
LOAD_PLACE = re.compile(r"ivec2 (ipos|input_pos|input_pixel) = (.*);")
VECTOR = re.compile(r"V4 (res|s)(\d+) = V4\((.*)\);")
PRODUCT = re.compile(r"res(\d+) \+= M4\((.*)\) \* i(\d*)_(\d)_(\d);")

HALVES = ["#define V4 f16vec4", "#define M4 f16mat4", "#define F float16_t"]
EXTENSION = "#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable"
TYPES = [
    [EXTENSION, *HALVES],
    ["#ifdef GL_EXT_shader_explicit_arithmetic_types_float16", EXTENSION, *HALVES,
     "#else", "#define V4 vec4", "#define M4 mat4", "#define F float", "#endif"],
]


class ComputePass(Pass):
    """`texels` across and down of what it writes for a pixel; `threshold`: runs if both axes are scaled by more."""

    DIRECTIVES = Pass.DIRECTIVES | {"COMPUTE"}

    def __init__(self, text):
        super().__init__(text)
        for types in TYPES:
            if self.body[:len(types)] == types:
                self.body = self.body[len(types):]
        self.texels = tuple(self.size(key, axis) for key, axis in (("WIDTH", "w"), ("HEIGHT", "h")))
        when = WHEN.fullmatch(self.one("WHEN", ""))
        if self.one("HOOK") != "MAIN" or not when:
            self.unsupported("directives")
        self.threshold = float(when[1])

    def size(self, key, axis):
        match = SIZE.fullmatch(self.one(key, f"HOOKED.{axis} 1 *"))
        if not match or match[1] != axis or float(match[2]) % 1:
            self.unsupported(f"//!{key}")
        return int(float(match[2]))

    def expect(self, body, actual):
        for line, expected in zip(actual, body):
            if line != expected:
                self.unsupported(f"{line!r}, not {expected!r}")
        if len(actual) != len(body):
            self.unsupported("length")


class Convolution(ComputePass):
    """Its channel n is `bias[n]` plus, for each `tap: rows` of `weights`, the row n times the channels of `source` at that
    offset; then, with `slopes`, negative ones times `slopes[n]` (PReLU), or with `is_clamped`, clamped to 0-1 (Hardtanh).
    `source` is a convolution's name or HOOKED."""

    def __init__(self, text):
        super().__init__(text)
        self.source = self.one("BIND")
        self.reads = sum(line.startswith("inp[") for line in self.body)
        self.writes = sum(line.startswith("imageStore(") for line in self.body)
        self.slopes = []
        self.is_clamped = any(line.startswith("res0 = clamp(") for line in self.body)
        self.bias = []
        self.weights = {tap: [[0.0] * (4 * self.reads) for _ in range(4 * self.writes)] for tap in TAPS}
        actual = self.normalized()
        tile = LOAD_TILE.search(" ".join(actual))
        # As `texels`, of what it reads.
        self.source_texels = tuple(map(int, tile.groups())) if tile else (1, 1)
        self.expect(self.code(), actual)
        across, down = self.texels
        if (self.one("COMPONENTS"), self.one("COMPUTE")) != ("4", f"{8 * across} {8 * down} 8 8") or not self.save:
            self.unsupported("directives")
        if across * down < self.writes:
            self.unsupported("size")

    def normalized(self):
        """The code with # for its numbers, which this collects, and one spelling of what the converter varies."""
        lines, products, texels, place = [], [], [], None
        for line in self.body:
            if match := LOAD_PLACE.fullmatch(line):
                place = match.groups()
                continue
            if place and line.startswith("inp["):
                name, value = place
                # As written, where precedence needs no parentheses.
                line = line.replace(f"{name} *", f"({value}) *").replace(name, value)
            if match := VECTOR.fullmatch(line):
                name, n, values = match.groups()
                collected = self.bias if name == "res" else self.slopes
                if len(collected) != 4 * int(n):
                    self.unsupported(f"order of {name}{n}")
                collected += map(float, numbers(values, 4))
                lines.append(f"V4 {name}{n} = V4(#);")
            elif match := PRODUCT.fullmatch(line):
                write, read, x, y = (int(match[n] or 0) for n in (1, 3, 4, 5))
                if max(x, y) > 2 or write >= self.writes or read >= self.reads:
                    self.unsupported(line)
                # A matrix's columns.
                for n, value in enumerate(numbers(match[2], 16)):
                    self.weights[x - 1, y - 1][4 * write + n % 4][4 * read + n // 4] = float(value)
                products.append(f"res{write} += M4(#) * i{match[3]}_{x}_{y};")
            elif line.startswith("V4 i"):
                texels.append(line)
            else:
                lines.append(line)
        end = lines.index("ivec2 obase = ivec2(gl_GlobalInvocationID) * ivec2({}, {});".format(*self.texels))
        return lines[:end] + sorted(texels) + sorted(products) + lines[end:]

    def code(self):
        """The GLSL of a convolution of this shape, normalized."""
        tile = self.source_texels
        is_first = self.source == "HOOKED"
        place = "base + ivec2(x, y) - offset"
        if is_first:
            loads = [f"inp[y][x] = V4(HOOKED_mul * texelFetch(HOOKED_raw, {place}, 0));"]
        else:
            loads = [f"inp[{n}][y][x] = V4({self.source}_mul * texelFetch({self.source}_raw, "
                     f"({place}) * ivec2{tile} + ivec2({n % tile[0]}, {n // tile[0]}), 0));" for n in range(self.reads)]
        names = ["" if is_first else str(n) for n in range(self.reads)]
        taps = [(x + 1, y + 1) for x, y in TAPS]
        layers = "" if is_first else f"[{self.reads}]"
        results = []
        for n in range(self.writes):
            if self.slopes:
                results += [f"V4 s{n} = V4(#);", f"res{n} = max(res{n}, V4(0.0)) + s{n} * min(res{n}, V4(0.0));"]
            if self.is_clamped:
                results.append(f"res{n} = clamp(res{n}, V4(0.0), V4(1.0));")
            results.append(f"imageStore(out_image, obase + ivec2({n % self.texels[0]}, {n // self.texels[0]}), res{n});")
        return [
            "const ivec2 ksize = ivec2(3, 3);",
            "const ivec2 offset = ksize / 2;",
            "const ivec2 wg_size = ivec2(gl_WorkGroupSize);",
            "const ivec2 isize = wg_size + ksize - 1;",
            f"shared V4 inp{layers}[isize.y][isize.x];",
            "void hook() {",
            "const uvec2 local_xy = gl_LocalInvocationID.xy;",
            "ivec2 base = ivec2(gl_WorkGroupID) * wg_size;",
            "for (uint y = local_xy.y; y < isize.y; y += wg_size.y) {",
            "for (uint x = local_xy.x; x < isize.x; x += wg_size.x) {",
            *loads,
            "}",
            "}",
            "barrier();",
            *[f"V4 res{n} = V4(#);" for n in range(self.writes)],
            *sorted(f"V4 i{name}_{x}_{y} = inp{layers and f'[{name}]'}[local_xy.y + {y}][local_xy.x + {x}];" for name in names for x, y in taps),
            *sorted(f"res{n} += M4(#) * i{name}_{x}_{y};" for n in range(self.writes) for name in names for x, y in taps),
            f"ivec2 obase = ivec2(gl_GlobalInvocationID) * ivec2{self.texels};",
            *results,
            "}",
        ]


class PixelShuffle(ComputePass):
    """The picture, `scale` times HOOKED's size: channel scale² * c + scale * y + x of the last convolution at the pixel
    (x, y) of color c, plus HOOKED's color if `adds_picture`; HOOKED's alpha; clamped to 0-1."""

    def __init__(self, text):
        super().__init__(text)
        self.source, *hooked = self.all("BIND")
        self.scale = self.texels[0]
        self.adds_picture = "result.rgb += orig.rgb;" in self.body
        tile = re.search(r"ipos \* ivec2\((\d), (\d)\);", " ".join(self.body))
        # As `Convolution.texels`, of what it reads.
        self.source_texels = tuple(map(int, tile.groups())) if tile else self.unsupported("input")
        # Half where a file defines V4; the code is otherwise the same.
        body = [re.sub(r"V4\((texelFetch\(.*\) \* \w+_mul)\);", r"\1;", line) for line in self.body]
        body = [re.sub(r"= (\w+_mul) \* (texelFetch\(.*\));", r"= \2 * \1;", line) for line in body]
        body = [re.sub(r"^V4 ", "vec4 ", line).replace("vec4(clamp(result, V4(0.0), V4(1.0)))", "clamp(result, 0.0, 1.0)") for line in body]
        index = "idx" if self.adds_picture else "sub_idx"
        self.expect([
            "void hook() {",
            "ivec2 opos = ivec2(gl_GlobalInvocationID.xy);",
            f"ivec2 ipos = opos / {self.scale};",
            f"ivec2 sub = opos % {self.scale};",
            f"int {index} = sub.y * {self.scale} + sub.x;",
            f"ivec2 base_pixel = ipos * ivec2{self.source_texels};",
            "vec4 orig = texelFetch(HOOKED_raw, ipos, 0) * HOOKED_mul;",
            *(self.residual() if self.adds_picture else self.clipped()),
            "imageStore(out_image, opos, clamp(result, 0.0, 1.0));",
            "}",
        ], body)
        if hooked != ["HOOKED"] or self.save != "MAIN" or self.texels != (self.scale, self.scale) or self.one("COMPUTE") != "32 32 32 32":
            self.unsupported("directives")

    def residual(self):
        """The converter's lines at 2x, where a color is a texel."""
        return [
            *[f"vec4 tile{color} = texelFetch({self.source}_raw, base_pixel + ivec2({n}, 0), 0) * {self.source}_mul;" for n, color in enumerate("RGB")],
            "vec4 result;",
            *[f"result.{color.lower()} = tile{color}[idx];" for color in "RGB"],
            "result.a = orig.a;",
            "result.rgb += orig.rgb;",
        ]

    def clipped(self):
        """Its lines at any scale."""
        across = self.source_texels[0]
        lines = ["vec4 result = vec4(0.0, 0.0, 0.0, orig.a);"]
        for n, color in enumerate("rgb"):
            lines += [
                f"int ch{n} = {n * self.scale**2} + sub_idx;",
                f"int tile{n} = ch{n} / 4;",
                f"int comp{n} = ch{n} % 4;",
                f"ivec2 toff{n} = ivec2(tile{n} % {across}, tile{n} / {across});",
                f"vec4 tv{n} = texelFetch({self.source}_raw, base_pixel + toff{n}, 0) * {self.source}_mul;",
                f"result.{color} = tv{n}[comp{n}];",
            ]
        return lines


def parse(path):
    """The file's convolutions, each of which reads the one before it, and the pass that shuffles the last one's result."""
    # A pass starts with //!HOOK here.
    *texts, last = ["//!HOOK" + text for text in path.read_text().split("//!HOOK")[1:]]
    convolutions = [Convolution(text) for text in texts]
    shuffle = PixelShuffle(last)
    source = "HOOKED"
    for pass_ in [*convolutions, shuffle]:
        if pass_.source != source or pass_.threshold != shuffle.threshold:
            pass_.unsupported("input or //!WHEN")
        source = pass_.save
    for before, pass_ in zip(convolutions, [*convolutions[1:], shuffle]):
        if pass_.source_texels != before.texels or pass_ is not shuffle and pass_.reads != before.writes:
            pass_.unsupported("layout of its input")
    if any(row[3] for rows in convolutions[0].weights.values() for row in rows):
        convolutions[0].unsupported("weight of alpha")
    is_activated = [bool(pass_.slopes) or pass_.is_clamped for pass_ in convolutions]
    # Four channels a texture.
    if is_activated != [True] * (len(convolutions) - 1) + [False] or convolutions[-1].writes != -(-3 * shuffle.scale**2 // 4):
        convolutions[-1].unsupported("activations or result")
    return convolutions, shuffle
