"""Metal kernels for networks of ArtCNN's architecture, from 3x3 convolutions that a module's generator parsed.

mpv runs a pass for each convolution. These rules give the same result with fewer and smaller dispatches:

- Fold: a convolution without an activation is linear, so the one that reads it reads its input instead, with 5x5
  weights that are the product of both. A sum of two layers folds each. The folded layer needs no texture.
- Edges: outside the picture every layer is 0, in training and in ArtCNN's shaders, but folded weights would compute the
  folded layer there too. So the picture's outermost pixels take off again what came through those texels, in a function
  that is not inlined: inlined, it doubles the time of the last kernel for every pixel.
- Bands: the kernels run on one band of the picture after another (`DispatchList`), so each computes the rows beyond the
  band's that later layers read of scratch textures: `margin`.

The last convolution writes the four pixels Depth-to-Space takes from it. The arithmetic is half precision, as in mpv on
Apple GPUs. Textures hold four channels each: mpv's tiles of one large texture read slower.

A convolution is an object with
- `description`, and `unsupported(what)`, which fails;
- `inputs`, the names of the layers whose sum it reads, "LUMA" for the picture, and `save`, its own;
- `writes`, the number of its textures, `bias`, and `weights`, {tap of TAPS: rows of a weight for each input channel}:
  its result is `bias` plus, for each tap, the rows times the channels at that offset;
- `is_activated`: then 0 for negative ones.
"""

import msl
from msl import KERNEL, halves

# The 3x3 texels a convolution reads, in the GLSL's order.
TAPS = [(x, y) for y in (-1, 0, 1) for x in (-1, 0, 1)]


class Sum:
    """`bias` plus `weights`, {texture: {tap: rows}}, as a convolution's."""

    def __init__(self, bias):
        self.bias = list(bias)
        self.weights = {}

    def add(self, outer, inner, side=None):
        """`outer.weights` of the convolution `inner`'s result; or with `side`, a function of an offset from an
        outermost pixel, less what of it comes through texels beyond."""
        sign = 1 if side is None else side.sign
        weights = self.weights.setdefault(inner.inputs[0], {})
        for tap, outer_rows in outer.weights.items():
            if side is not None and not side.is_beyond(tap):
                continue
            for n, outer_row in enumerate(outer_rows):
                self.bias[n] += sign * sum(a * b for a, b in zip(outer_row, inner.bias))
            for inner_tap, inner_rows in inner.weights.items():
                offset = (tap[0] + inner_tap[0], tap[1] + inner_tap[1])
                # The input is 0 there.
                if side is not None and not side.is_inside(offset):
                    continue
                columns = list(zip(*inner_rows))
                rows = weights.setdefault(offset, [[0.0] * len(columns) for _ in outer_rows])
                for row, outer_row in zip(rows, outer_rows):
                    for n, column in enumerate(columns):
                        row[n] += sign * sum(a * b for a, b in zip(outer_row, column))


class Side:
    """Outermost pixels: `x` is -1 on the left, 1 on the right; `y` -1 at the top, 1 at the bottom; both in a corner,
    whose texel beyond both sides each of them takes off, so that it is added once again."""

    def __init__(self, x, y):
        self.x, self.y = x, y
        self.sign = 1 if x and y else -1
        conditions = [f"pixel.{axis} == {'0' if at < 0 else f'last.{axis}'}" for axis, at in (("x", x), ("y", y)) if at]
        self.condition = " && ".join(conditions)

    def is_beyond(self, tap):
        return (not self.x or tap[0] == self.x) and (not self.y or tap[1] == self.y)

    def is_inside(self, offset):
        return offset[0] * self.x <= 0 and offset[1] * self.y <= 0


SIDES = [Side(x, y) for x, y in ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1))]


class Layer:
    """Convolutions that run as one kernel: `sum`, plus those of `edges`, [(`Side`, `Sum`)], for the pixels there."""

    def __init__(self, convolution, linear):
        """`linear`: the convolutions without an activation before it, by what they save."""
        self.convolution = convolution
        self.descriptions = [linear[name].description for name in convolution.inputs if name in linear] + [convolution.description]
        self.sum = Sum(convolution.bias)
        folded = [linear[name] for name in convolution.inputs if name in linear]
        for name in convolution.inputs:
            if name not in linear:
                self.sum.weights[name] = convolution.weights
        for inner in folded:
            if len(inner.inputs) != 1 or inner.inputs[0] in linear or inner.inputs[0] in self.sum.weights:
                inner.unsupported("input of a layer without an activation")
            self.sum.add(convolution, inner)
        self.edges = []
        for side in SIDES if folded else []:
            edge = Sum([0.0] * len(convolution.bias))
            for inner in folded:
                edge.add(convolution, inner, side)
            self.edges.append((side, edge))

    @property
    def reach(self):
        """The rows above and below its own that it reads of scratch textures."""
        return max((abs(y) for name, taps in self.sum.weights.items() if name != "LUMA" for _, y in taps), default=0)


def make_layers(convolutions):
    """The convolutions' layers, each a kernel."""
    linear = {}
    layers = []
    for convolution in convolutions:
        if convolution.is_activated or convolution is convolutions[-1]:
            layers.append(Layer(convolution, linear))
        else:
            linear[convolution.save] = convolution
    return layers


def terms(sum_):
    """Adds the weights of a `Sum` to `r0`…"""
    lines = []
    for name, taps in sum_.weights.items():
        is_luma = name == "LUMA"
        rows = next(iter(taps.values()))
        for texel in range(1 if is_luma else len(rows[0]) // 4):
            for (x, y), rows in sorted(taps.items(), key=lambda tap: tap[0][::-1]):
                texture = name if is_luma else f"{name}_{texel}"
                position = "float2(pixel) + 0.5f" if is_luma else "position"
                sample = f"{texture}.sample(artcnn::texel, {position}, level(0), int2({x}, {y}))"
                # Float: a 10-bit plane's samples may be small, and half would round them.
                lines.append(f"l = half(band.multiplier * {sample}.r);" if is_luma else f"t = {sample};")
                for write in range(len(rows) // 4):
                    if is_luma:
                        weights = f"half4({halves(rows[4 * write + n][0] for n in range(4))}), l"
                    else:
                        weights = f"half4x4({halves(rows[4 * write + n % 4][4 * texel + n // 4] for n in range(16))}), t"
                    lines.append(f"r{write} = artcnn::add(r{write}, {weights});")
    return lines


def kernel(function, layer, writes, margin):
    """The layer's MSL, which writes the textures `writes`; `margin` as `shared::Band.place`'s."""
    sum_ = layer.sum
    results = [f"r{n}" for n in range(len(sum_.bias) // 4)]
    # What it reads: names and their types.
    reads = []
    for name, taps in sum_.weights.items():
        channels = len(next(iter(taps.values()))[0])
        reads += [("LUMA", "texture2d<float> ")] if name == "LUMA" else [(f"{name}_{n}", "texture2d<half> ") for n in range(channels // 4)]
    first = reads[0][0]
    textures = reads + [(name, "texture2d<half, access::write> ") for name in writes]
    arguments = ["constant shared::Band &band [[buffer(0)]]"]
    arguments += [f"{kind}{name} [[texture({n})]]" for n, (name, kind) in enumerate(textures)]
    # What `terms` reads a texel into.
    temporaries = []
    if "LUMA" in sum_.weights:
        temporaries.append("half l;")
    if set(sum_.weights) != {"LUMA"}:
        temporaries.append("half4 t;")
    arguments.append("uint2 gid [[thread_position_in_grid]]")
    places = ["const uint2 pixel = band.pixel(gid);", "const float2 position = float2(gid) + 0.5f;"]
    places = [place for place, names in zip(places, ({"LUMA"}, set(sum_.weights) - {"LUMA"})) if names & set(sum_.weights)]

    body = [f"gid = band.place(gid, {margin});", *places]
    body += [f"half4 {result} = half4({halves(sum_.bias[4 * n:4 * n + 4])});" for n, result in enumerate(results)]
    body += temporaries + terms(sum_)
    source = ""
    if layer.edges:
        if first != "LUMA":
            layer.convolution.unsupported("edges without LUMA, whose size is the picture's")
        body += [
            f"const uint2 last = uint2(LUMA.get_width(), LUMA.get_height()) - 1;",
            "if (any(pixel == 0) || any(pixel == last)) {",
            f"    {function}_edges({', '.join(['band', *[name for name, _ in reads], *results, 'gid', 'last'])});",
            "}",
        ]
        edges = [*places, *temporaries]
        for side, edge in layer.edges:
            edges.append(f"if ({side.condition}) {{")
            edges += [f"    {result} += half4({halves(edge.bias[4 * n:4 * n + 4])});" for n, result in enumerate(results)]
            edges += [f"    {line}" for line in terms(edge)]
            edges.append("}")
        parameters = ["constant shared::Band &band", *[f"{kind}{name}" for name, kind in reads]]
        parameters += [*[f"thread half4 &{result}" for result in results], "uint2 gid", "uint2 last"]
        source = msl.function(f"[[gnu::noinline]] static void {function}_edges", parameters, edges) + "\n"
    if writes == ["output"]:
        body.append("artcnn::write_x2(output, band.pixel(gid), r0);")
    else:
        body += [f"{name}.write(max({result}, 0.0h), gid);" for name, result in zip(writes, results)]
    return f"{source}// {', '.join(layer.descriptions)}\n{msl.function(f'{KERNEL} {function}', arguments, body)}"


def port(name, convolutions):
    """The network's MSL, with functions named after `name`; and the lines of its catalog entry for the node:
    `scratchCount`, textures of rgba16Float, and `dispatches`."""
    layers = make_layers(convolutions)
    kernels = []
    dispatches = []
    # A layer reads the one before it only, so what it reads and what it writes take turns in two sets.
    textures = {"LUMA": [".input"]}
    count = max(layer.convolution.writes for layer in layers)
    margins = [sum(layer.reach for layer in layers[n + 1:]) for n in range(len(layers))]
    for n, layer in enumerate(layers):
        function = f"{name.lower()}_{n}"
        writes = [f"{layer.convolution.save}_{i}" for i in range(layer.convolution.writes)]
        reads = [texture for read in layer.sum.weights for texture in textures[read]]
        textures = {"LUMA": [".input"], layer.convolution.save: [f".scratch({n % 2 * count + i})" for i in range(count)]}
        is_last = layer is layers[-1]
        kernels.append(kernel(function, layer, ["output"] if is_last else writes, margins[n]))
        bound = ", ".join(reads + ([".output"] if is_last else textures[layer.convolution.save]))
        dispatches.append(f"                Dispatch(function: \"{function}\", textures: [{bound}], margin: {margins[n]}),")
    entry = [
        f"            scratchCount: {2 * count},",
        "            dispatches: [",
        *dispatches,
        "            ]",
    ]
    return "\n".join(kernels), entry
