# k7 Anime

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.k7anime`) that upscales modern animation with clean lines 2x. It ports the k7_modernAnime mpv shaders of [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit) to Metal and matches mpv's output with a PSNR of at least 68 dB.

## Usage

[Install](../README.md#installation) the module and add k7 Anime to **Postprocessing** (`dev.lanstar.k7anime.upscale` in `render.display-nodes`).

| Parameter | Values |
| --- | --- |
| `variant` | `Standard` (default): k7_modernAnime_FHD<br>`DT`: k7_modernAnime_DT_FHD |

- Both are the same network with different weights. The author does not say what DT means. On synthetic pictures, `DT` removes more noise but leaves blurred edges less sharp than `Standard`.
- The author trained it only on a small set of clean, modern animation. It does not suit live action.
- It reconstructs R, G, and B, not only luma.
- It runs only when both width and height grow by more than 1.2x. If the output is not 2x, Flow scales the rest.
- Output is clamped to 0–1. HDR is untested.

From 1080p to 2160p, both variants take about 5.0 ms of GPU time per frame (M4 Max, preliminary) and 46 MB of intermediate textures.

## Development

Setup and commands are in the [root README](../README.md#development).

- `scripts/generate.py` writes `Sources/K7Anime/Shaders/*.metal` and `Catalog.swift` from the GLSL. The header of `Shared/scripts/playkit_msl.py` explains how it saves operations and runs in bands. `Shared/scripts/playkit_cnn.py` parses the GLSL written by mpv_PlayKit's converter and fails on any other format.
- `k7_modernAnime_FHD_x2_TEX` is not included: it is the same network written another way.

## License

MIT, see [LICENSE](LICENSE), which includes the notice of k7_modernAnime.
