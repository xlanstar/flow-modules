"""Qualcomm's mpv shaders this module ports, as mpv_PlayKit converted them: the pinned source and its files."""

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
    "QCOM/QCOM_SGSR_RT.glsl": "0c7443316f31fb604a97cb2638e3a7658b4837ea23d0d2ca31881c59b609c78f",
    "QCOM/QCOM_SGSR_luma_RT.glsl": "ff6f6d66ff0176991e5458a1cb5fb32514c7422e62dc2690a1bf1185323f23fe",
    "QCOM/QCOM_quicksrnet_small_x2.glsl": "6602e17bc2e27cb750963fae5610dc109822712c9ba877bcbc1b5fd247dc5be5",
    "QCOM/QCOM_quicksrnet_small_x3.glsl": "cca03df11dc57e5400b1ad3f1b95a944e4ff98190ac5972937bc663d0852d9db",
    "QCOM/QCOM_quicksrnet_small_x4.glsl": "9c32750ef17e3ed9be115c848ba33886736bb53e5d964abebced444b2b346202",
    "QCOM/QCOM_quicksrnet_medium_x2.glsl": "16e2cb4a2b31f7c33e36a3e3a597b9f57335b52e12d1f730d82d3633ba4efde7",
    "QCOM/QCOM_quicksrnet_medium_x3.glsl": "671dea373eebac0c7657c548e46ea7a1ead02b6ed763404cafc9ba3389d48e23",
    "QCOM/QCOM_quicksrnet_medium_x4.glsl": "583ae5f677d8a047aafc7092aa88586de822db89929c6c31e808ff7a8bcdb030",
}

# Of `sgsr`, by `SGSRNode.Variant`.
SGSR = {"QCOM_SGSR_RT": "RGB", "QCOM_SGSR_luma_RT": "Luma"}


def fetch():
    """The paths of the pinned GLSL: of Snapdragon GSR by variant, and of QuickSRNet by its name in the catalog."""
    paths = {path.stem: path for path in mpv_glsl.fetch(CACHE, URL, FILES).values()}
    networks = {name.removeprefix("QCOM_quicksrnet_"): path for name, path in paths.items() if name not in SGSR}
    return {variant: paths[name] for name, variant in SGSR.items()}, networks
