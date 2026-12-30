"""Sirosky's Ani4K v2 and AniSD ArtCNN shaders for mpv: the pinned releases, their files, and what each is for."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "Shared/scripts"))
import mpv_glsl  # noqa: E402

URL = "https://github.com/Sirosky/Upscale-Hub/releases/download/"
# Downloaded GLSL, not committed.
CACHE = ROOT / "tmp/upscale-hub"

# Path below URL, which starts with the release's tag: SHA-256. The _CMP files are the same networks in compute shaders.
FILES = {
    "Ani4k-v2-ArtCNN/Ani4Kv2_ArtCNN_C4F32_i2.glsl": "c92fabe5990edb0582bae020e1b1d4728bc1bb2e8bdc45f68d7f2c94f1b046ab",
    "Ani4k-v2-ArtCNN/Ani4Kv2_ArtCNN_C4F32_i2_CMP.glsl": "623db68581e5b72fdb304c6e149842adc86df16731d8dc834bab25051af8c38b",
    "AniSD-ArtCNN/AniSD_ArtCNN_C4F32_i4.glsl": "7790bf1372250f9b429a198b8b603dd0b0b8a72edf7670003bb1df79fca3d46d",
    "AniSD-ArtCNN/AniSD_ArtCNN_C4F32_i4_CMP.glsl": "edbe2964f21c2b63588ca17dc6936ceff089919b285e9bef25313b884e700655",
}

MODELS = {"Ani4Kv2": "Ani4K v2", "AniSD": "AniSD"}


def fetch(suffix=""):
    """The path of each model's pinned GLSL file; with "_CMP", of its compute shaders."""
    files = {file: digest for file, digest in FILES.items() if file.endswith("_CMP.glsl") == (suffix == "_CMP")}
    return {path.name.partition("_")[0]: path for path in mpv_glsl.fetch(CACHE, URL, files).values()}
