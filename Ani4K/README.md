# Ani4K & AniSD

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.ani4k`) that upscales the luma of animation 2x. It ports the mpv shaders of [Ani4K v2](https://github.com/Sirosky/Upscale-Hub/releases/tag/Ani4k-v2-ArtCNN) and [AniSD](https://github.com/Sirosky/Upscale-Hub/releases/tag/AniSD-ArtCNN) to Metal, which Sirosky trained on the C4F32 architecture of [ArtCNN](https://github.com/Artoriuz/ArtCNN). It matches mpv's output with a PSNR of at least 58 dB (56 dB for test pictures of only a few pixels).

**The weights are CC BY-NC 4.0: no commercial use.** See [License](#license).

## Usage

The module is not in Community Modules. With Flow 0.2.0 or later, install the `.flowmodule` or [build it](#development), then add Ani4K & AniSD to **Postprocessing** in **Settings › Processing** (`dev.lanstar.ani4k.upscale` in `render.display-nodes`).

| Parameter | Values |
| --- | --- |
| `model` | `Ani4K v2` (default): modern HD animation, from Blu-ray to poor web releases<br>`AniSD`: SD and DVD animation; cleans up and deblurs |

- Only luma is reconstructed; Flow upscales chroma to the new size with bilinear. RGB sources have no luma plane and are skipped.
- It runs only when both width and height grow by more than 1.2x, as in [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit); the original has no condition. If the output is not 2x, Flow scales the rest.
- Pixels outside the picture are 0, as in training and in the original compute shaders (`_CMP`). The original fragment shaders repeat the edge pixels instead, so results differ within 7 source pixels of the edge.
- HDR is untested.

From 1080p to 2160p on an M4 Max (preliminary, measured while the GPU had other work):

| | GPU time per frame | Intermediate textures |
| --- | --- | --- |
| `Ani4K v2` | 12.0 ms | 90 MB |
| `AniSD` | 11.9 ms | 90 MB |

Like `HQ` of ArtCNN, it is best on a Max GPU. Flow bypasses it when the GPU can't keep up.

## Development

Setup and commands are in the [root README](../README.md#development).

- `scripts/generate.py` writes `Sources/Ani4K/Shaders/*.metal` and `Catalog.swift` from the GLSL. The rules shared with ArtCNN are in `Shared/scripts/artcnn_msl.py`.

## License

`MIT AND CC-BY-NC-4.0`. Full texts and notices are in [LICENSE](LICENSE).

- **Weights** (the numbers in `Sources/Ani4K/Shaders/*.metal`): by Sirosky, [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/), converted to half-precision Metal constants. Attribution is required and **commercial use is not allowed**. This also applies to the whole module, as it contains the weights.
- **Code**: MIT, with the notice of the ArtCNN architecture (Joao Chrisostomo).
