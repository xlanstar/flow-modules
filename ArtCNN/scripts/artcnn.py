"""ArtCNN's mpv shaders this module ports: the pinned source, its files, and what each is for."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "Shared/scripts"))
import mpv_glsl  # noqa: E402

COMMIT = "0837e5326e710f49e2ab0a8d995da0708047442e"
URL = f"https://raw.githubusercontent.com/Artoriuz/ArtCNN/{COMMIT}/"
# Downloaded GLSL, not committed.
CACHE = ROOT / f"tmp/artcnn-{COMMIT[:7]}"

# Path in the repository: SHA-256. The same files as in release v1.6.2.
FILES = {
    "GLSL/ArtCNN_C4F16.glsl": "03d0b3d31cb82c898a94a46663021a3e8f02c5a21d69c5cfdf0208de4bfd453e",
    "GLSL/ArtCNN_C4F16_DS.glsl": "57df650fddec3969e17799f5522c9b03dd2d33b1aeace237fef216bf3858125a",
    "GLSL/ArtCNN_C4F16_DN.glsl": "047f33cd43ca3751b00c7c81206e076ac921c1fbc06d49f23010a0b428271acf",
    "GLSL/ArtCNN_C4F32.glsl": "f773bce6cf5fe7e5e5d599a695edd40df5cd7a20c3d08c4d164d07591d5bead3",
    "GLSL/ArtCNN_C4F32_DS.glsl": "a04c9cba6fbb8e6db9239d61848390208aedf8e348ef116e12174c803d22077e",
    "GLSL/ArtCNN_C4F32_DN.glsl": "6b51a6f7d75826c9492c3f78b5e60acffa24a71928e2d47c4a329423922a143c",
}

QUALITIES = {"C4F16": "Fast", "C4F32": "HQ"}
VARIANTS = {"": "Neutral", "DS": "Denoise + Sharpen", "DN": "Denoise + Soften"}


def fetch():
    """The path of each pinned GLSL file, by name, without "ArtCNN_"."""
    return {path.stem.replace("ArtCNN_", "", 1): path for path in mpv_glsl.fetch(CACHE, URL, FILES).values()}
