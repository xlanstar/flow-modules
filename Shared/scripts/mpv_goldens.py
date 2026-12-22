"""Renders the references the modules' tests compare with: mpv's gpu-next running the original GLSL.

mpv's settings leave only the shaders: the source is tagged BT.1886 like the target, so it reaches the screen unchanged
(bit-exact without shaders), bilinear scalers, no dithering, 16-bit screenshots. Needs mpv and ffmpeg (Homebrew); mpv
opens a window briefly for each case.
"""

import argparse
import array
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

MPV_ARGUMENTS = [
    "--no-config", "--really-quiet", "--pause", "--audio=no", "--vo=gpu-next", "--focus-on=never",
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


def run(arguments):
    result = subprocess.run(arguments, capture_output=True)
    if result.returncode != 0:
        sys.exit(f"{arguments[0]} failed ({result.returncode}): {result.stderr.decode().strip()}")
    return result.stdout


def raw(picture, out, pixel_format, size):
    """The top left `size`. Only lossless conversions: swscale's RGB24 to RGB48 is off by up to 1.1/255."""
    crop = f"crop={size[0]}:{size[1]}:0:0:exact=1"
    out.write_bytes(run(["ffmpeg", "-v", "error", "-i", str(picture), "-vf", crop, "-f", "rawvideo", "-pix_fmt", pixel_format, "-"]))


def write_gray(path, luma, size, bits=8):
    """`luma`, rows of integers, as full-range 4:2:0 without color, which reaches R, G, and B as it is; beside it as
    <id>.luma, raw and little-endian. Not by ffmpeg, which converts between ranges unasked."""
    (width, height), sample = size, "B" if bits == 8 else "H"
    plane = array.array(sample, luma).tobytes()
    chroma = array.array(sample, [2**bits // 2] * (2 * ((width + 1) // 2) * ((height + 1) // 2))).tobytes()
    header = f"YUV4MPEG2 W{width} H{height} F25:1 Ip A1:1 C420{'' if bits == 8 else f'p{bits}'} XCOLORRANGE=FULL\nFRAME\n"
    path.with_suffix(".luma").write_bytes(plane)
    path.write_bytes(header.encode() + plane + chroma)


def render(source, shaders, size, out, script):
    # A window on a Retina display has even sizes; a margin leaves the video an odd one, at its top left.
    window = [n + n % 2 for n in size]
    margins = [f"--video-margin-ratio-{edge}={(outer - inner) / outer}"
               for edge, outer, inner in zip(("right", "bottom"), window, size)]
    arguments = ["mpv", *MPV_ARGUMENTS, *margins, f"--script={script}", f"--script-opts=golden-out={out}",
                 f"--geometry={window[0]}x{window[1]}", "--glsl-shaders=" + ":".join(map(str, shaders))]
    # mpv now and then quits before its screenshot.
    for _ in range(3):
        out.unlink(missing_ok=True)
        run([*arguments, str(source)])
        if out.exists():
            break
    else:
        sys.exit(f"mpv wrote no {out.name}")
    probe = run(["ffprobe", "-v", "error", "-show_entries", "stream=width,height", "-of", "csv=p=0", str(out)])
    if [int(v) for v in probe.decode().strip().split(",")] != window:
        sys.exit(f"{out.name}: mpv's window is not {window[0]}x{window[1]}")


def make(directory, description, make_sources, cases):
    """The script's `main`: writes `directory`, whose Swift reader is `Goldens`.

    `make_sources()` writes the sources there and returns {id: (path, size)}. For each of `cases`, (id, source id, GLSL
    paths, output size), <id>.png is mpv's window screenshot, and <id>.rgb48 the video in it as raw little-endian RGB48.
    cases.json lists the sources and the cases with their sizes."""
    parser = argparse.ArgumentParser(description=description, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--filter", help="only cases whose id matches")
    arguments = parser.parse_args()
    for tool in ("mpv", "ffmpeg"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} not found; brew install {tool}")
    directory.mkdir(exist_ok=True)
    sources = make_sources()
    manifest = directory / "cases.json"
    pictures = {case["id"]: case for case in json.loads(manifest.read_text())["cases"]} if manifest.exists() else {}
    with tempfile.TemporaryDirectory() as temporary:
        script = Path(temporary) / "shot.lua"
        script.write_text(SHOT_SCRIPT)
        for case, source, shaders, size in cases:
            if arguments.filter and not re.search(arguments.filter, case):
                continue
            out = directory / f"{case}.png"
            render(sources[source][0], shaders, size, out, script)
            raw(out, directory / f"{case}.rgb48", "rgb48le", size)
            pictures[case] = {"id": case, "width": size[0], "height": size[1]}
            print(case)
    version = run(["mpv", "--version"]).decode().split("\n")[0]
    manifest.write_text(json.dumps({
        "mpv": version,
        "sources": [{"id": source, "width": size[0], "height": size[1]} for source, (_, size) in sources.items()],
        "cases": sorted(pictures.values(), key=lambda case: case["id"]),
    }, indent=2) + "\n")
