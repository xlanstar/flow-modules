"""Anime4K v4.0.1's mpv shaders this module ports: the pinned source, its files, and the official modes."""

import hashlib
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Downloaded GLSL, not committed.
CACHE = ROOT / "tmp/anime4k-4.0.1"

TAG = "v4.0.1"
COMMIT = "4029bf701ecaa15f163cdc49cffe5501c1acf410"
URL = f"https://raw.githubusercontent.com/bloc97/Anime4K/{COMMIT}/"

# Every shader the official modes use, in each size; path in the repository: SHA-256.
FILES = {
    "glsl/Restore/Anime4K_Clamp_Highlights.glsl": "a2a9bf7fbc1d75d09660ca2e701e4d7fb0cf5457b94da47e1825032fa2b3671a",
    "glsl/Restore/Anime4K_Restore_CNN_S.glsl": "97c24dc370ab300c108bfaa09db7f175aeff343674842c299cf3940a3d330427",
    "glsl/Restore/Anime4K_Restore_CNN_M.glsl": "67ea3ed26539e8de3b7d307688535d2ff17e8d147e11dda0247da7770dbecf41",
    "glsl/Restore/Anime4K_Restore_CNN_L.glsl": "d6efe215e6ee8af1ec560478a91afc1df83fac4ba43b2c806ee61ca2267ed674",
    "glsl/Restore/Anime4K_Restore_CNN_VL.glsl": "35036722733305cd4d4e57660b883bbe2569ba2914033c254327107d7b77e35e",
    "glsl/Restore/Anime4K_Restore_CNN_UL.glsl": "81ec48ff700108c8e1571ed82d4527006ee200c05e94f8b7f836c02179169b40",
    "glsl/Restore/Anime4K_Restore_CNN_Soft_S.glsl": "9f6867f2ef42786729522d86fe24147cb4ea145418e3974df70496acf52dc392",
    "glsl/Restore/Anime4K_Restore_CNN_Soft_M.glsl": "a78a2c76898e08e09e442a9628c64208c26e8e15789649b8755223f009794c02",
    "glsl/Restore/Anime4K_Restore_CNN_Soft_L.glsl": "8f2a5c73b526c6e4c67bce0366f7dcd7410bfa4a31e718240d86f53660788e63",
    "glsl/Restore/Anime4K_Restore_CNN_Soft_VL.glsl": "094334b0e20c1a201fe4941c7c68de72451e5aee9efb5524d7fb82b12dca64b9",
    "glsl/Restore/Anime4K_Restore_CNN_Soft_UL.glsl": "41d71cad7b2f3af9086852fca70046f763272d2cb49dd83de9647d942866cac8",
    "glsl/Upscale/Anime4K_Upscale_CNN_x2_S.glsl": "4c53ec2e287908f7ee7bcb266b0170421626d663576468b7d7dafc62962649a4",
    "glsl/Upscale/Anime4K_Upscale_CNN_x2_M.glsl": "716e02098a68f0d648761f2b96b4dd139e1cb09b174bb369fca3aa34328fff7e",
    "glsl/Upscale/Anime4K_Upscale_CNN_x2_L.glsl": "db1fedf7be82f6fd9034e6bf39b64daf2b7576988bb584ec38f24f5236b1cd97",
    "glsl/Upscale/Anime4K_Upscale_CNN_x2_VL.glsl": "5638fe31c37c151a3443fea3451a3ef91af073f4dbb9615f6c0d1e29db11493d",
    "glsl/Upscale/Anime4K_Upscale_CNN_x2_UL.glsl": "fa7cf0ecc1cca84d8291bbff5a42b60f5816d57b4e97d42bc377235ac8db02e8",
    "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_S.glsl": "1a45ad3aa20d8368399f2fd46791deed957c2fd0a4afd131cc92516827abab93",
    "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_M.glsl": "8c72b042e2301fe66a45c3089720459148e2504cd72af16f9c0d5017ff14181e",
    "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_L.glsl": "6cc4604c9544fd4fd9e3a75fd797511bf5fe1e626e9e1dbcee03302823a63207",
    "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_VL.glsl": "359c48fe5a317fbc6b706ce368401eef496e84ed98abac7a43efebca2b65d79b",
    "glsl/Upscale+Denoise/Anime4K_Upscale_Denoise_CNN_x2_UL.glsl": "38bd11e7e92ff1a615a274be912d6f2cfe67f5b43771f0383a91c6ab3d0f8cb6",
    "glsl/Upscale/Anime4K_AutoDownscalePre_x2.glsl": "8c58291740146bd766a4d73f132775a797fe80f7d07919b5d767e27a5dc85656",
    "glsl/Upscale/Anime4K_AutoDownscalePre_x4.glsl": "5af62d8cd844916dc1126613e13bad3beab195787f93a71200b47c6ec78f2e41",
}


def _mode(restore, upscale, second_restore, second_upscale):
    """The shader order of GLSL_Instructions.md: restore and first upscale, the downscalers, then the second pair."""
    first = ["Clamp_Highlights", *restore, upscale]
    return [f"Anime4K_{name}" for name in [*first, "AutoDownscalePre_x2", "AutoDownscalePre_x4", *second_restore, second_upscale]]


def _modes(big, small):
    return {
        "A": _mode([f"Restore_CNN_{big}"], f"Upscale_CNN_x2_{big}", [], f"Upscale_CNN_x2_{small}"),
        "B": _mode([f"Restore_CNN_Soft_{big}"], f"Upscale_CNN_x2_{big}", [], f"Upscale_CNN_x2_{small}"),
        "C": _mode([], f"Upscale_Denoise_CNN_x2_{big}", [], f"Upscale_CNN_x2_{small}"),
        "A+A": _mode([f"Restore_CNN_{big}"], f"Upscale_CNN_x2_{big}", [f"Restore_CNN_{small}"], f"Upscale_CNN_x2_{small}"),
        "B+B": _mode([f"Restore_CNN_Soft_{big}"], f"Upscale_CNN_x2_{big}", [f"Restore_CNN_Soft_{small}"], f"Upscale_CNN_x2_{small}"),
        "C+A": _mode([], f"Upscale_Denoise_CNN_x2_{big}", [f"Restore_CNN_{small}"], f"Upscale_CNN_x2_{small}"),
    }


# GLSL_Instructions.md of v4.0.1: "higher-end GPU" (HQ) and "lower-end GPU" (Fast), in mpv's order.
MODES = {
    **{f"{name} (HQ)": shaders for name, shaders in _modes("VL", "M").items()},
    **{f"{name} (Fast)": shaders for name, shaders in _modes("M", "S").items()},
}


def name(path):
    return Path(path).stem


def fetch():
    """The pinned GLSL files in CACHE, downloaded once and checked; name: path."""
    paths = {}
    for file, digest in FILES.items():
        path = CACHE / file
        if not path.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            with urllib.request.urlopen(URL + file.replace("+", "%2B"), timeout=30) as response:
                path.write_bytes(response.read())
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != digest:
            path.unlink()
            raise SystemExit(f"{file}: SHA-256 {actual}, expected {digest}")
        paths[name(file)] = path
    return paths
