"""Sources for the references of modules that upscale the luma plane; see `mpv_goldens`.

They are full-range 4:2:0 without color (.y4m), so that mpv's R, G, and B are the luma; <id>.luma is their luma plane,
raw and little-endian.
"""

import array
import random

import mpv_goldens

# Of source-8bit and source-10bit.
WIDTH, HEIGHT = 384, 216
# So small that a pixel is at several edges; mpv's window is at least 258 pixels wide, so it scales them up.
TINY = {(1, 1): 320, (2, 1): 320, (1, 2): 320, (5, 4): 64}
# Of source-odd: both axes odd, the output at the source's aspect.
ODD_SOURCE = (387, 219)
ODD_SIZE = (1019, 573)


def make_sources(directory):
    """For `mpv_goldens.make`: writes source-8bit, source-10bit, source-odd, and the source-<width>x<height> of `TINY`."""
    sources = {}
    for name, bits, (width, height) in (("8bit", 8, (WIDTH, HEIGHT)), ("10bit", 10, (WIDTH, HEIGHT)), ("odd", 8, ODD_SOURCE)):
        # Sharp synthetic edges and text beside fractal detail, scaled down so that it uses all 10 bits.
        left = width // 2
        picture = (f"testsrc2=s={width}x{height},crop={left}:{height}:0:0:exact=1,format=gray16le[a];"
                   f"mandelbrot=s={2 * (width - left)}x{2 * height},format=gray16le,scale={width - left}:{height}:flags=area[b];"
                   "[a][b]hstack,format=gray16le")
        gray = array.array("H", mpv_goldens.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", picture, "-frames:v", "1", "-f", "rawvideo", "-"]))
        # From black to white, where the shaders clamp.
        black, white = min(gray), max(gray)
        path = directory / f"source-{name}.y4m"
        mpv_goldens.write_gray(path, [round((value - black) / (white - black) * (2**bits - 1)) for value in gray], (width, height), bits)
        sources[f"source-{name}"] = (path, (width, height))
    for width, height in TINY:
        path = directory / f"source-{width}x{height}.y4m"
        noise = random.Random(1)
        mpv_goldens.write_gray(path, [noise.randrange(256) for _ in range(width * height)], (width, height))
        sources[path.stem] = (path, (width, height))
    return sources
