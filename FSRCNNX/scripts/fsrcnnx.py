"""FSRCNNX's mpv shaders this module ports: the pinned sources, their files, and what the user calls each."""

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "Shared/scripts"))
import mpv_glsl  # noqa: E402

# Downloads, not committed.
CACHE = ROOT / "tmp/fsrcnnx-1.1"

IGV = "https://github.com/igv/FSRCNN-TensorFlow/releases/download/1.1/"
HELPSEEKER = "https://github.com/HelpSeeker/FSRCNN-TensorFlow/releases/download/1.2_distort/"
# Has igv's LineArt shader, which is no file of its own in the release.
ARCHIVE = "checkpoints_params.7z"

# By release, file: SHA-256.
FILES = {
    IGV: {
        "FSRCNNX_x2_16-0-4-1.glsl": "d5a24a271e5d9a3f7f7a053b150c460a44c25b3cf7f770857d57cc3a2e1c9965",
        "FSRCNNX_x2_8-0-4-1.glsl": "e800dbc5c1c95185cc82216c597724533ff5f2880179f256eef600f03e8dc2ae",
        ARCHIVE: "87907b0d4d16e41dfdac66aa0bda44aa04d3cdae5d2af5074c594464cd667eaa",
    },
    HELPSEEKER: {
        "FSRCNNX_x2_16-0-4-1_distort.glsl": "71c40b215208160f07884ed59f1be425a0221efc8953ed0940b18d6c5f034ff5",
        "FSRCNNX_x2_16-0-4-1_anime_distort.glsl": "b2cf855c4e00baa609a6a5691ad0a36dc1fc1a349ca9de79ac479cea9cb1ca05",
    },
}
ARCHIVED = {"FSRCNNX_x2_8-0-4-1_LineArt.glsl": "c8fc86578c44f2f0de309bbf8f6bf8b0e71e0b5183cd2df4b70e5ceed332e065"}

# In the parameter's order; by the GLSL file's name without "FSRCNNX_".
MODELS = {
    "x2_16-0-4-1": "HQ",
    "x2_16-0-4-1_distort": "HQ Distort",
    "x2_16-0-4-1_anime_distort": "HQ Anime Distort",
    "x2_8-0-4-1": "Fast",
    "x2_8-0-4-1_LineArt": "Fast LineArt",
}


def fetch():
    """The path of each pinned GLSL file, by name, in the order of `MODELS`."""
    paths = {}
    for url, files in FILES.items():
        paths.update(mpv_glsl.fetch(CACHE, url, files))
    archive = paths.pop(ARCHIVE)
    for file in ARCHIVED:
        if not (CACHE / file).exists():
            # macOS's tar reads 7z.
            subprocess.run(["/usr/bin/tar", "-xf", archive, "-C", CACHE, file], check=True)
    # Only checks them: they exist.
    paths.update(mpv_glsl.fetch(CACHE, IGV, ARCHIVED))
    names = {path.stem.replace("FSRCNNX_", "", 1): path for path in paths.values()}
    return {name: names[name] for name in MODELS}
