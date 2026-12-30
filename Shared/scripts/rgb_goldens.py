"""Sources for the references of modules that process R, G, and B; see `mpv_goldens`.

They are RGB pictures (.png); <id>.rgb24 or <id>.rgb48 holds their pixels, raw and little-endian.
"""

import mpv_goldens

# Of source-8bit and source-16bit.
SIZE = (384, 216)
# Of source-odd.
ODD_SOURCE = (387, 219)
# Both axes odd, the output at the source's aspect.
ODD_SIZE = (1019, 573)
# So small that a pixel is at several edges; mpv's window is at least 258 pixels wide, so it scales them up.
TINY = {(1, 1): 320, (2, 1): 320, (1, 2): 320, (5, 4): 64}


def picture(width, height, pixel_format):
    """Sharp synthetic edges and text beside fractal detail, scaled down so that it uses all 16 bits."""
    left = width // 2
    return (f"testsrc2=s={width}x{height},crop={left}:{height}:0:0:exact=1,format=gbrp16le[a];"
            f"mandelbrot=s={2 * (width - left)}x{2 * height},format=gbrp16le,scale={width - left}:{height}:flags=area[b];"
            f"[a][b]hstack,format={pixel_format}")


def make_sources(directory):
    """For `mpv_goldens.make`: writes source-8bit, source-16bit, source-odd, and the source-<width>x<height> of `TINY`."""
    # The PNG's format, and the raw one it converts to without loss.
    eight, sixteen = ("rgb24", "rgb24"), ("rgb48be", "rgb48le")
    sources = {
        "source-8bit": (picture(*SIZE, "rgb24"), SIZE, eight),
        "source-16bit": (picture(*SIZE, "rgb48be"), SIZE, sixteen),
        "source-odd": (picture(*ODD_SOURCE, "rgb24"), ODD_SOURCE, eight),
    }
    for width, height in TINY:
        noise = f"color=gray:s={width}x{height},format=gbrp,noise=alls=100:all_seed=1,format=rgb24"
        sources[f"source-{width}x{height}"] = (noise, (width, height), eight)
    for name, (graph, size, (_, raw)) in sources.items():
        path = directory / f"{name}.png"
        mpv_goldens.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", graph, "-frames:v", "1", str(path)])
        mpv_goldens.raw(path, directory / f"{name}.{raw.removesuffix('le')}", raw, size)
    return {name: (directory / f"{name}.png", size) for name, (_, size, _) in sources.items()}
