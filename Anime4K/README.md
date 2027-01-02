# Anime4K

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.anime4k`) that restores and upscales animation. It ports the mpv shaders of [Anime4K](https://github.com/bloc97/Anime4K) v4.0.1 to Metal and matches mpv's output with a PSNR of at least 66 dB.

## Usage

[Install](../README.md#installation) the module and add Anime4K to **Postprocessing** (`dev.lanstar.anime4k.mode` in `render.display-nodes`).

| Parameter | Values |
| --- | --- |
| `mode` | `A` (default): strong blur or compression artifacts, as in most 1080p animation<br>`B`: slight blur, ringing, or aliasing, as in most 720p animation<br>`C`: almost no degradation<br>`A+A`, `B+B`, `C+A`: restore again after upscaling. Sharper; only for upscaling 2x or more |
| `quality` | `HQ` (default), `Fast` |

These are Anime4K's [12 official combinations](https://github.com/bloc97/Anime4K/blob/v4.0.1/GLSL_Instructions.md). You can add the node several times; each works on its own. If the picture needs no upscaling, it is only restored.

From 1080p to 2160p on an M4 Max:

| | GPU time per frame | Intermediate textures |
| --- | --- | --- |
| `HQ` | 3–7 ms | 40 MB |
| `Fast` | 1–3 ms | 17 MB |

## Development

Setup and commands are in the [root README](../README.md#development).

- `scripts/generate.py` writes the CNNs in `Sources/Anime4K/Shaders/` and `Catalog.swift` from the GLSL. Its header explains how it merges passes, saves operations, and runs in bands. `ClampHighlights.metal` and `Resample.metal` (AutoDownscalePre) are written by hand.
- Each shader is one node per hook, in the order of mpv's `glsl-shaders`. `configure` skips those the output size does not need.
- Only the shaders of the official combinations are included. To add other sizes (L, UL, and so on), list them in `FILES` and `_modes` in `scripts/anime4k.py`.

## License

MIT, see [LICENSE](LICENSE), which includes Anime4K's notice. AutoDownscalePre is in the public domain.
