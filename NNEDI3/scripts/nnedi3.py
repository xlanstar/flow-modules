"""NNEDI3's mpv shaders this module ports: the pinned sources, and the ten networks."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent / "Shared/scripts"))
import mpv_glsl  # noqa: E402

REPOSITORY = "https://raw.githubusercontent.com/bjin/mpv-prescalers"
# The branch `source` has the weights and the generator of the shaders, `master` the shaders.
SOURCE_COMMIT = "6b9ba842a05a113a75e5a2ac3d0a7f00f21ffbae"
SHADER_COMMIT = "b3f0a59d68f33b7162051ea5970a5169558f0ea2"
# Downloads, not committed.
CACHE = ROOT / "tmp"

NEURONS = (16, 32, 64, 128, 256)
WINDOWS = ("8x4", "8x6")

WEIGHTS = ("weights/nnedi3_weights.bin", "c98f0d347146daeddf687648b887b992219c0520c41ef72db0e1019fcf4ceae8")
# (neurons, window): SHA-256 of gather/nnedi3-nns<neurons>-win<window>.hook, faster in mpv than those that do not gather.
SHADERS = {
    (16, "8x4"): "311da142b5c8f6fed6f5c10b3fa8331701f62ad46b32bd3032dcdd78e8bb8f0d",
    (32, "8x4"): "2646da3cf79ff289f5dc60edd7dfd88f0b5eccb4f7ff11a5dfb7531f49336e50",
    (64, "8x4"): "713ba88762ce87210c4594e67fc41d0d1a944dc24ab6a8a44c4c5a5d2d40df4a",
    (128, "8x4"): "7f30e9ffbe0529ab3191566c018caf7e42d125f595be0412efe9f45e9a3d285e",
    (256, "8x4"): "2be3b3b1548e37dc1d8540e36e4d62be53d3b0f551410e508e140f05c74b349f",
    (16, "8x6"): "43523accbd49f47bf1bec4c60ec7b46f2fa158a3e839be18901daa0b09338d1a",
    (32, "8x6"): "68c8d144feb0261e857487a960b38a9812786b7ec8b32bab6c03b67a2f59c252",
    (64, "8x6"): "2c5fb64598645e73348fc6a5cdbf18ef0aacde2cc1bb3b9cca3f62c7966324f4",
    (128, "8x6"): "c86d29da4013754ed5b064cebee0e05a5304c1cd764af35b38f7fd7adf2107f7",
    (256, "8x6"): "3a89ad78d45a5e265d982b22553beeb03b783844031846cb6eea3567d0ddbd60",
}


def fetch_weights():
    file, digest = WEIGHTS
    return mpv_glsl.fetch(CACHE / f"source-{SOURCE_COMMIT[:7]}", f"{REPOSITORY}/{SOURCE_COMMIT}/", {file: digest})[file]


def fetch_shaders():
    """The path of the GLSL of each (neurons, window)."""
    files = {network: f"gather/nnedi3-nns{network[0]}-win{network[1]}.hook" for network in SHADERS}
    digests = {file: SHADERS[network] for network, file in files.items()}
    paths = mpv_glsl.fetch(CACHE / f"master-{SHADER_COMMIT[:7]}", f"{REPOSITORY}/{SHADER_COMMIT}/", digests)
    return {network: paths[file] for network, file in files.items()}
