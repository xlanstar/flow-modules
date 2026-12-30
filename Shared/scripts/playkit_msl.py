"""Metal kernels for the CNNs that playkit_cnn parses. mpv keeps a layer's channels side by side in one large texture, and
runs a pass for each convolution and one that shuffles channels to pixels. Here:

- Textures hold four channels each, and what a layer reads and what it writes take turns in two sets of them.
- The last convolution writes the picture itself.
- Pairs: in networks of up to 16 channels a thread computes two rows with Winograd's F(2, 3): of each column of texels
  four products with a matrix, not six. On an M4 Max that takes 1 to 6% less time than a row a thread, and a sixth less
  than two rows without it. With 32 channels it takes twice as long as a row a thread.
- Bands: the kernels run on one band of the picture after another (`DispatchList`), so each computes the rows beyond the
  band's that later layers read: `margin`, one for each of them.

The arithmetic is half precision, as in mpv, but the sums of the larger networks: QuickSRNet has weights up to 28 that
cancel, and for a fifth more time its picture is 5 to 7 dB closer to that of mpv in single precision. The kernels call
functions in the module's namespace: those of Shared/Shaders/PlayKitCNN.h, and `prelu` for the networks with one.
"""

import msl
from msl import halves

# How a thread of two rows takes its part of a column of texels, {0} at the top: (a value, the variable of result {} that
# gets it, and its weights from those of the texel above, beside, and below).
STEPS = [
    ("{0} - {2}", "r{}_0", (1, 0, 0)),
    ("{3} - {1}", "r{}_1", (0, 0, 1)),
    ("{1} + {2}", "both{}", (0.5, 0.5, 0.5)),
    ("{2} - {1}", "difference{}", (0.5, -0.5, 0.5)),
]


def product(namespace, result, weights, value):
    # The first layer ignores the picture's alpha.
    if any(weights[12:]):
        return f"{result} = {namespace}::add({result}, half4x4({halves(weights)}), {value});"
    return f"{result} = {namespace}::add({result}, half3x4({halves(weights[:12])}), {value}.rgb);"


def convolve(namespace, convolution, names):
    """For one row: computes r<result>, in single precision, from the textures `names`."""
    lines = [f"float4 r{n} = float4({halves(convolution.bias[4 * n:4 * n + 4])});" for n in range(convolution.writes)]
    lines.append("half4 t;")
    for read, name in enumerate(names):
        for (x, y), rows in convolution.weights.items():
            lines.append(f"t = {name}.sample({namespace}::texel, position, level(0), int2({x}, {y}));")
            for n in range(convolution.writes):
                weights = [rows[4 * n + row][4 * read + channel] for channel in range(4) for row in range(4)]
                lines.append(product(namespace, f"r{n}", weights, "t"))
    return lines


def convolve_pair(namespace, convolution, names):
    """For two rows, with `STEPS`, in half precision: computes r<result>_<row> from the textures `names`."""
    results = range(convolution.writes)
    lines = []
    for n in results:
        lines.append(f"half4 both{n} = half4({halves(convolution.bias[4 * n:4 * n + 4])});")
        lines.append(f"half4 r{n}_0 = 0.0h, r{n}_1 = 0.0h, difference{n} = 0.0h;")
    lines.append("half4 t0, t1, t2, t3, t;")
    for read, name in enumerate(names):
        for x in (-1, 0, 1):
            lines += [f"t{n} = {name}.sample({namespace}::texel, position, level(0), int2({x}, {n - 1}));" for n in range(4)]
            column = [convolution.weights[x, y] for y in (-1, 0, 1)]
            for value, result, scales in STEPS:
                lines.append(f"t = {value.format('t0', 't1', 't2', 't3')};")
                for n in results:
                    weights = [sum(scale * rows[4 * n + row][4 * read + channel] for scale, rows in zip(scales, column))
                               for channel in range(4) for row in range(4)]
                    lines.append(product(namespace, result.format(n), weights, "t"))
    for n in results:
        lines += [f"r{n}_0 = both{n} + (r{n}_0 + difference{n});", f"r{n}_1 = both{n} + (r{n}_1 - difference{n});"]
    return lines


def activated(namespace, convolution, n, value):
    if convolution.is_clamped:
        return f"saturate({value})"
    return f"{namespace}::prelu({value}, half4({halves(convolution.slopes[4 * n:4 * n + 4])}))"


def kernel(namespace, function, convolution, margin, rows, write_pixels):
    """The convolution's MSL; the last one's writes the picture. `margin` and `rows` as `shared::Band.place`'s."""
    is_first, is_last = convolution.source == "HOOKED", margin == 0
    reads = ["MAIN"] if is_first else [f"{convolution.source}_{n}" for n in range(convolution.reads)]
    writes = ["output"] if is_last else [f"{convolution.save}_{n}" for n in range(convolution.writes)]
    textures = [("texture2d<half>", name) for name in reads]
    if is_last:
        textures.append(("texture2d<float>", "MAIN"))
    textures += [("texture2d<float, access::write>" if is_last else "texture2d<half, access::write>", name) for name in writes]
    arguments = ["constant shared::Band &band [[buffer(0)]]"]
    arguments += [f"{kind} {name} [[texture({n})]]" for n, (kind, name) in enumerate(textures)]
    arguments.append("uint2 gid [[thread_position_in_grid]]")
    position = f"const float2 position = float2({'band.pixel(gid)' if is_first else 'gid'}) + 0.5f;"
    if rows == 2:
        body = [f"gid = band.place(gid, {margin}, 2);", "const uint2 below = gid + uint2(0, 1);", position, *convolve_pair(namespace, convolution, reads)]
        places = [("gid", "_0"), ("below", "_1")]
    else:
        body = [f"gid = band.place(gid, {margin});", position, *convolve(namespace, convolution, reads)]
        places = [("gid", "")]
    for place, row in places:
        results = [f"r{n}{row}" for n in range(convolution.writes)]
        if is_last:
            body.append(write_pixels(results, f"band.pixel({place})"))
        else:
            values = results if rows == 2 else [f"half4({result})" for result in results]
            body += [f"{name}.write({activated(namespace, convolution, n, value)}, {place});" for n, (name, value) in enumerate(zip(writes, values))]
    return f"// {convolution.description}\n{msl.function(f'{msl.KERNEL} {function}', arguments, body)}"


def network(namespace, prefix, convolutions, write_pixels):
    """The MSL of the kernels, `<prefix>_<n>`; the Swift lines of their `Dispatch`es, each at the indent of an array's
    elements in a catalog; and how many scratch textures of `rgba16Float` they need.

    `write_pixels(results, place)`: the line of MSL that writes the output's pixels of the picture's pixel `place` to
    `output`, from the last convolution's `results` (`half4`, or `float4` in the larger networks) and the picture, `MAIN`."""
    count = max(convolution.writes for convolution in convolutions[:-1])
    rows = 2 if count <= 4 else 1
    kernels, dispatches = [], []
    reads = [".input"]
    for n, convolution in enumerate(convolutions):
        function, margin = f"{prefix}_{n}", len(convolutions) - 1 - n
        writes = [f".scratch({n % 2 * count + i})" for i in range(convolution.writes)]
        if convolution is convolutions[-1]:
            writes = [".input", ".output"]
        kernels.append(kernel(namespace, function, convolution, margin, rows, write_pixels))
        dispatches.append(f"                Dispatch(function: \"{function}\", textures: [{', '.join(reads + writes)}], margin: {margin}{', rows: 2' if rows == 2 else ''}),")
        reads = writes
    return "\n".join(kernels), dispatches, 2 * count
