"""k7_modernAnime's mpv shaders this module ports: the pinned source, its files, and what each is for."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "Shared/scripts"))
import mpv_glsl  # noqa: E402

COMMIT = "0b844fb9f17e51a7efb7644dae166e7dc558e768"
URL = f"https://raw.githubusercontent.com/hooke007/mpv_PlayKit/{COMMIT}/portable_config/shaders/"
# Downloaded GLSL, not committed.
CACHE = ROOT / f"tmp/mpv_playkit-{COMMIT[:7]}"

# Path below `URL`: SHA-256.
FILES = {
    "ESRGAN/k7_modernAnime_FHD_x2.glsl": "420e81ec49005960298b175a51257bd184c4b3dc8dcda29956eb8a4f278a6ab5",
    "ESRGAN/k7_modernAnime_DT_FHD_x2.glsl": "d4243814980e875fd246fab2f0420b93de0dcbc086c87ea1f810d0df79813837",
}

# The variant of each file, by its stem.
VARIANTS = {"k7_modernAnime_FHD_x2": "Standard", "k7_modernAnime_DT_FHD_x2": "DT"}


def fetch():
    """The path of each pinned GLSL file, by variant."""
    return {VARIANTS[path.stem]: path for path in mpv_glsl.fetch(CACHE, URL, FILES).values()}
