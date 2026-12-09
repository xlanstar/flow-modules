#!/usr/bin/env python3
"""Renders the references the tests compare the Metal port against: Anime4K's GLSL through mpv's gpu-next.

  scripts/make-goldens.py [--filter REGEX]

Writes goldens/ (not committed): source.png, a test picture, and its raw RGB24 (.rgb24); for each case <id>.png, mpv's
window screenshot with the case's shaders at the case's output size, and its raw little-endian RGB48 (.rgb48); and
cases.json.
Cases: each shader alone at an output size it runs at, and each official mode at 1x, 1.5x, 2x, 3x, and 4x (1.5x and 3x
run AutoDownscalePre). mpv's settings leave only the shaders: the source is tagged BT.1886 like the target, so
it reaches the screen unchanged (bit-exact without shaders), bilinear scalers, no dithering, 16-bit screenshots.
Needs mpv and ffmpeg (Homebrew); mpv opens a window briefly for each case.
"""

import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile

import anime4k

GOLDENS = anime4k.ROOT / "goldens"
WIDTH, HEIGHT = 384, 216
# Sharp synthetic edges and text beside fractal detail; mpv windows under about 208 pixels high get letterboxed.
SOURCE_FILTER = f"testsrc2=s={WIDTH // 2}x{HEIGHT}[a];mandelbrot=s={WIDTH // 2}x{HEIGHT}[b];[a][b]hstack,format=rgb24"

MPV_ARGUMENTS = [
    "--no-config", "--really-quiet", "--pause", "--audio=no", "--vo=gpu-next",
    "--scale=bilinear", "--cscale=bilinear", "--dscale=bilinear", "--correct-downscaling=no",
    "--linear-downscaling=no", "--sigmoid-upscaling=no", "--dither-depth=no", "--deband=no", "--hdr-compute-peak=no",
    "--screenshot-format=png", "--screenshot-high-bit-depth=yes", "--screenshot-tag-colorspace=no",
    "--osc=no", "--osd-level=0", "--vf=format:gamma=bt.1886:primaries=bt.709",
    "--target-prim=bt.709", "--target-trc=bt.1886", "--target-colorspace-hint=no",
]

SHOT_SCRIPT = """
local out = mp.get_opt("golden-out")
mp.register_event("playback-restart", function()
    mp.add_timeout(0.2, function()
        mp.commandv("screenshot-to-file", out, "window")
        mp.command("quit")
    end)
end)
"""

SCALES = [1, 1.5, 2, 3, 4]


def run(arguments):
    result = subprocess.run(arguments, capture_output=True)
    if result.returncode != 0:
        sys.exit(f"{arguments[0]} failed ({result.returncode}): {result.stderr.decode().strip()}")
    return result.stdout


def shader_scale(name):
    if "Upscale" in name:
        return 2
    return {"Anime4K_AutoDownscalePre_x2": 1.5, "Anime4K_AutoDownscalePre_x4": 3}.get(name, 1)


def cases():
    for name in anime4k.FILES:
        shader = anime4k.name(name)
        yield f"shader-{shader}", [shader], shader_scale(shader)
    for mode, shaders in anime4k.MODES.items():
        slug = re.sub(r"[^A-Za-z+]+", "-", mode).strip("-")
        for scale in SCALES:
            yield f"mode-{slug}-{scale:g}x", shaders, scale


def raw(png, out, pixel_format):
    """Only lossless conversions: swscale's RGB24 to RGB48 is off by up to 1.1/255."""
    out.write_bytes(run(["ffmpeg", "-v", "error", "-i", str(png), "-f", "rawvideo", "-pix_fmt", pixel_format, "-"]))


def render(paths, shaders, size, out, script, source):
    arguments = ["mpv", *MPV_ARGUMENTS, f"--script={script}", f"--script-opts=golden-out={out}",
                 f"--geometry={size[0]}x{size[1]}", "--glsl-shaders=" + ":".join(str(paths[s]) for s in shaders)]
    # mpv now and then quits before its screenshot.
    for _ in range(3):
        out.unlink(missing_ok=True)
        run([*arguments, str(source)])
        if out.exists():
            break
    else:
        sys.exit(f"mpv wrote no {out.name}")
    probe = run(["ffprobe", "-v", "error", "-show_entries", "stream=width,height", "-of", "csv=p=0", str(out)])
    if [int(v) for v in probe.decode().strip().split(",")] != list(size):
        sys.exit(f"{out.name}: mpv's window is not {size[0]}x{size[1]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--filter", help="only cases whose id matches")
    arguments = parser.parse_args()
    for tool in ("mpv", "ffmpeg"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} not found; brew install {tool}")
    paths = anime4k.fetch()
    GOLDENS.mkdir(exist_ok=True)
    source = GOLDENS / "source.png"
    run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", SOURCE_FILTER, "-frames:v", "1", str(source)])
    raw(source, GOLDENS / "source.rgb24", "rgb24")
    manifest = GOLDENS / "cases.json"
    previous = {case["id"]: case for case in json.loads(manifest.read_text())["cases"]} if manifest.exists() else {}
    with tempfile.TemporaryDirectory() as temporary:
        script = anime4k.Path(temporary) / "shot.lua"
        script.write_text(SHOT_SCRIPT)
        for case, shaders, scale in cases():
            if arguments.filter and not re.search(arguments.filter, case):
                continue
            size = (round(WIDTH * scale), round(HEIGHT * scale))
            out = GOLDENS / f"{case}.png"
            render(paths, shaders, size, out, script, source)
            raw(out, GOLDENS / f"{case}.rgb48", "rgb48le")
            previous[case] = {"id": case, "shaders": shaders, "width": size[0], "height": size[1]}
            print(case)
    version = run(["mpv", "--version"]).decode().split("\n")[0]
    manifest.write_text(json.dumps({"mpv": version, "width": WIDTH, "height": HEIGHT,
                                    "cases": sorted(previous.values(), key=lambda c: c["id"])}, indent=2) + "\n")


if __name__ == "__main__":
    main()
