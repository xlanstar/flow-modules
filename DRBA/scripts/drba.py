"""DistilDRBA's network this module ports: the pinned source and its files."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "Shared/scripts"))
import mpv_glsl  # noqa: E402

COMMIT = "db51bdeb452685cba9aee227c6dba42e67753b55"
URL = f"https://raw.githubusercontent.com/routineLife1/DistilDRBA/{COMMIT}/"
# Downloaded files, not committed.
CACHE = ROOT / f"tmp/distildrba-{COMMIT[:7]}"

WEIGHTS = {"weights/v2_lite.pkl": "9de2437c40928d13c48fff0d5e1021b78c8446d544143a964d56c8a2b387c3ed"}
# What scripts/make-goldens.py runs.
MODEL = {
    "models/drba/distilDRBA_v2_lite.py": "140b846db992518d33f423633ecc9f7c8d82f2ca0696007dc066744f8ed0554f",
    "models/drba/warplayer.py": "49fa073596dbc3ff79fdbb52718e02959aed9022c44a280f44fe078f10082a77",
    "models/pytorch_msssim/__init__.py": "d2b92bbd2e7e5419add4368ec75870863e12ab5dfa66d6a2716127262f70aae0",
}


def fetch(files):
    """The path of each of `files`, {path in the repository: SHA-256}."""
    return mpv_glsl.fetch(CACHE, URL, files)
