# ArtCNN

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.artcnn`) that upscales the luma of animation and illustrations 2x. It ports the mpv shaders of [ArtCNN](https://github.com/Artoriuz/ArtCNN) (the same as in v1.6.2) to Metal and matches mpv's output with a PSNR of at least 55 dB. Most of the difference is mpv's own rounding.

## Usage

[Install](../README.md#installation) the module and add ArtCNN to **Postprocessing** (`dev.lanstar.artcnn.upscale` in `render.display-nodes`).

| Parameter | Values |
| --- | --- |
| `quality` | `Fast` (default): C4F16<br>`HQ`: C4F32; more accurate detail and lines for about 4x the GPU time |
| `variant` | `Neutral` (default): faithful to the source<br>`Denoise + Sharpen`: DS<br>`Denoise + Soften`: DN |

- Only luma is reconstructed; Flow upscales chroma to the new size with bilinear. RGB sources have no luma plane and are skipped.
- It runs only when both width and height grow by more than 1.3x. If the output is not 2x, Flow scales the rest.
- The networks were trained on 8-bit animation and illustrations. HDR is untested.

GPU time per frame and intermediate textures from 1080p to 2160p:

| | M4 Max (measured) | M1 (estimated) | Memory |
| --- | --- | --- | --- |
| `Fast` | 2.9 ms | about 18 ms | 45 MB |
| `HQ` | 11.8 ms | about 74 ms | 90 MB |

The estimates are scaled by GPU compute speed, not run on an M1. By them, a base M1 can play 24 and 30 fps with `Fast`; `HQ` is best on a Max GPU. Flow bypasses the node when the GPU can't keep up.

## Development

Setup and commands are in the [root README](../README.md#development).

- `scripts/generate.py` writes `Sources/ArtCNN/Shaders/*.metal` and `Catalog.swift` from the GLSL. The header of `Shared/scripts/artcnn_msl.py` explains how it merges convolutions, treats the picture's edges, and runs in bands.
- Only the stable C4F16 and C4F32 and their DS and DN variants are included. To add others, list them in `FILES` in `scripts/artcnn.py`.

## License

MIT, see [LICENSE](LICENSE), which includes ArtCNN's notice.
