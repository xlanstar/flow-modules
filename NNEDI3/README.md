# NNEDI3

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.nnedi3`) that upscales luma 2x with a small neural network, for smooth edges and diagonals with little aliasing. It ports the mpv shaders of [bjin/mpv-prescalers](https://github.com/bjin/mpv-prescalers) to Metal and matches mpv's output at 2x with a PSNR of at least 76 dB. Computing everything in 32 bits reaches only 78 to 79 dB; the rest is probably rounding, as the output is stored in half precision.

## Usage

[Install](../README.md#installation) the module and add NNEDI3 to **Postprocessing** (`dev.lanstar.nnedi3.upscale` in `render.display-nodes`).

| Parameter | Values |
| --- | --- |
| `neurons` | `16`, `32` (default), `64`, `128`, `256`. Doubling it about doubles the GPU time for slightly better quality |
| `window` | The area the network reads: `8x4` (default) or `8x6` (about 1.5x the GPU time) |

- **Set `render.scale` to `auto`**, which is sharper than the default bilinear. The output keeps the original samples but is shifted by half a pixel, and Flow's scaling shifts it back. With bilinear this softens the picture: at exactly 2x, each pixel is the average of 2 × 2 neighbors. The PSNR above is measured before the shift back, so it does not include this softening.
- Only luma is upscaled; Flow upscales chroma to the new size with bilinear. RGB sources have no luma plane and are skipped.
- Width and height are each doubled when they grow by more than about 1.41x. Usually both are; with non-square pixels it may be only one. If the output is not 2x, Flow scales the rest.

GPU time per frame from 1080p to 2160p on an M4 Max (preliminary, measured while the GPU had other work). Intermediate textures always take 1.4 MB.

| `neurons` | `8x4` | `8x6` |
| --- | --- | --- |
| 16 | 1.1 ms | 1.9 ms |
| 32 | 2.3 ms | 3.4 ms |
| 64 | 4.4 ms | 6.4 ms |
| 128 | 8.5 ms | 12.6 ms |
| 256 | 16.9 ms | 25.0 ms |

An M1 should take about 6 times as long, estimated from GPU compute speed, not measured. Flow bypasses the node when the GPU can't keep up.

## Development

Setup and commands are in the [root README](../README.md#development).

- `scripts/generate.py` writes `Sources/NNEDI3/Shaders/Weights.h` from the upstream weights. The kernels in `NNEDI3.metal` and `Network.h` are written by hand.
- `NodeSpec.offset` tells Flow's scaling about the half-pixel shift (`//!OFFSET`). mpv ignores the shift with `--scale=bilinear`; `scripts/make-goldens.py` explains how the comparison handles this.

## License

The whole module is GPL-3.0-or-later, unlike the MIT of this repository: mpv-prescalers is released under the LGPL, but its weights come from the nnedi3 filter by Kevin Stone (tritical), which is GPL. Full text and notices are in [LICENSE](LICENSE). The code in `Shared/` can still be used under MIT.
