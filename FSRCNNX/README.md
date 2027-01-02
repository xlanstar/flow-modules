# FSRCNNX

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.fsrcnnx`) that upscales luma 2x, for live action and animation. It ports the mpv shaders of [FSRCNNX](https://github.com/igv/FSRCNN-TensorFlow/releases/tag/1.1) 1.1 and [FSRCNNX-Distort](https://github.com/HelpSeeker/FSRCNN-TensorFlow/releases/tag/1.2_distort) 1.2 to Metal and matches mpv's output with a PSNR of at least 62 dB.

## Usage

[Install](../README.md#installation) the module and add FSRCNNX to **Postprocessing** (`dev.lanstar.fsrcnnx.upscale` in `render.display-nodes`). Its parameter is `model`:

| Value | Shader | For |
| --- | --- | --- |
| `Fast` (default) | 8-0-4-1 | Most videos |
| `Fast LineArt` | 8-0-4-1_LineArt | Animation and illustrations made of lines; natural images look like oil paintings |
| `HQ` | 16-0-4-1 | Most videos; more accurate detail for about 5x the GPU time |
| `HQ Distort` | 16-0-4-1_distort | Low-quality videos with strong compression artifacts; less sharp |
| `HQ Anime Distort` | 16-0-4-1_anime_distort | The same for animation; removes more artifacts, but also more detail |

- Only luma is reconstructed; Flow upscales chroma to the new size with bilinear. RGB sources have no luma plane and are skipped.
- As in the original shaders, it runs only when both width and height grow by more than 1.3x (`Distort`: 1.4x). If the output is not 2x, Flow scales the rest.
- HDR is untested.

From 1080p to 2160p on an M4 Max (preliminary: the minimum on a machine whose GPU had other work):

| | GPU time per frame | Intermediate textures |
| --- | --- | --- |
| `Fast` | 0.7 ms | 34 MB |
| `HQ` | 3.6 ms | 68 MB |

## Development

Setup and commands are in the [root README](../README.md#development).

- `scripts/generate.py` writes `Sources/FSRCNNX/Shaders/x2_*.metal` and `Catalog.swift` from the GLSL. Its header explains how it merges passes, computes two rows at a time, and runs in bands.
- `scripts/fsrcnnx.py` lists the shaders' sources and SHA-256. LineArt is in `checkpoints_params.7z` of igv's release.

## License

LGPL-3.0-or-later, see [LICENSE](LICENSE), which includes the full LGPL and GPL. igv's shaders use this license, so the port must too. HelpSeeker trained the two `Distort` versions on igv's code. Those files carry no license notice and their repository is MIT; the port is distributed under the LGPL as well. The code in `Shared/` remains MIT.
