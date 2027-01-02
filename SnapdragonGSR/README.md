# Snapdragon GSR & QuickSRNet

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.snapdragon-gsr`) with two upscalers published by Qualcomm: the fast [Snapdragon GSR](https://github.com/SnapdragonGameStudios/snapdragon-gsr) 1 and the neural network [QuickSRNet](https://github.com/quic/aimet-model-zoo/blob/develop/aimet_zoo_torch/quicksrnet/QuickSRNet.md). It ports the mpv shaders of [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit) to Metal and compares them with mpv's output. It is not a Qualcomm product and not endorsed by Qualcomm.

## Usage

[Install](../README.md#installation) the module and add either node to **Postprocessing** (`render.display-nodes`). HDR is untested with both.

### Snapdragon GSR

`dev.lanstar.snapdragon-gsr.sgsr` upscales to the output size in one step and sharpens edges. It runs only when both width and height grow.

| Parameter | Values |
| --- | --- |
| `variant` | `RGB` (default): sharpens R, G, and B by the edges in G<br>`Luma`: only luma; Flow upscales chroma with bilinear. RGB sources are skipped |
| `sharpness` | Strength of the sharpening, 1–8, default 2 |
| `threshold` | How much neighboring pixels must differ to count as an edge, 0–32 in 8-bit steps, default 8. Lower values sharpen more of the picture |

### QuickSRNet

`dev.lanstar.snapdragon-gsr.quicksrnet` reconstructs R, G, and B. It was trained on natural images.

| Parameter | Values |
| --- | --- |
| `model` | `Small` (default)<br>`Medium`: 1.8 to 2.3 times the GPU time |

- The output size decides the factor: 2x when both width and height grow by more than 1.2x, 3x above 2.2x, and 4x above 3.2x. Flow scales the rest. At 1.2x or less it does not run.
- Output is clamped to 0–1. Snapdragon GSR does not clamp pixels it leaves unsharpened.

### Performance

Upscaling to 2160p on an M4 Max (preliminary: the minimum on a machine whose GPU had other work):

| | Source | GPU time per frame | Intermediate textures |
| --- | --- | --- | --- |
| Snapdragon GSR | 1080p | 0.3 ms | none |
| QuickSRNet `Small` | 1080p | 10.1 ms | 90 MB |
| | 720p | 5.5 ms | 118 MB |
| | 540p | 4.5 ms | 66 MB |
| QuickSRNet `Medium` | 1080p | 23 ms | 90 MB |
| | 720p | 11 ms | 118 MB |
| | 540p | 8 ms | 66 MB |

## Development

Setup and commands are in the [root README](../README.md#development).

- Snapdragon GSR is written by hand in `Sources/SnapdragonGSR/Shaders/SGSR.metal`. `scripts/generate.py` writes QuickSRNet's `Shaders/QuickSRNet_*.metal` and `Catalog.swift` from the GLSL. The headers of `playkit_cnn.py` and `playkit_msl.py` in `Shared/scripts/` explain the parsing and porting rules.
- Snapdragon GSR hooks `main` (`Luma`: `plane(luma)`), as in mpv, and so reads the source's transfer function. A sampler at `scale` could be merged into Flow's pass, but Flow does not run list entries at `scale`, and the picture there is sigmoidal by default, which changes the meaning of the edge threshold.
- PSNR against mpv:
  - **Snapdragon GSR**: at least 62 dB. At 3x, some pixels fall exactly on the center of a source pixel, and rounding decides which side mpv takes; with those pixels it is 45 dB. The port always takes the same side. With the GLSL changed to do so too, it is at least 67 dB.
  - **QuickSRNet**: 49 to 56 dB. Some weights are as large as 28 and cancel each other out, and mpv computes in half precision: mpv itself is only 49.5 to 54.6 dB from a 64-bit computation (8-bit source, output at the network's factor; see `scripts/measure-precision.py`). Even an exact port would not reach 55 dB there. The port sums in single precision and is at least 57 dB from mpv with the GLSL changed to single precision.
- Not included:
  - `QCOM_SGEDS_ms_RT`: it runs after upscaling but reads the original picture, so it needs the picture's position and rotation in the output, which the SDK does not provide.
  - QuickSRNet 1.5x: the network has a different form, and 2x already runs from 1.2x.
  - QuickSRNet Large: mpv_PlayKit does not have it.

## License

MIT, see [LICENSE](LICENSE), which includes the BSD 3-Clause notices of Snapdragon GSR and QuickSRNet.
