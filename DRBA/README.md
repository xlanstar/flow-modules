# DRBA

A [Flow](https://flow.lanstar.dev) module (`dev.lanstar.drba`) that adds frames between those of the video for smoother motion. It ports v2_lite of [DistilDRBA](https://github.com/routineLife1/DistilDRBA) (`db51bde`) to Metal and matches PyTorch's output with a PSNR of at least 62 dB. The difference comes from half precision.

## Usage

Needs a Flow that supports `frame.node.window`: the first version after 0.2.0. Flow 0.2.0 refuses to install it.

[Install](../README.md#installation) the module and add DRBA to **Preprocessing** (`dev.lanstar.drba.interpolate` in `render.frame-nodes`).

| Parameter | Values |
| --- | --- |
| `rate` | `60 fps` (default), `120 fps`, `2x` (twice the source) |

- `60 fps` and `120 fps` are divided by 1.001 if the source is: 23.976 fps becomes 59.94 fps, 24 fps becomes 60 fps.
- It does not run if the source's frame rate is unknown or the target is less than 1.5 times it, such as 50 to 60 fps.
- It supports 8-bit and 10-bit Y'CbCr in 4:2:0, 4:2:2, and 4:4:4. RGB and grayscale sources are skipped.
- Optical flow is computed at 1/4 of the picture's size, or 1/8 if the short side is over 1440. The original Y', Cb, and Cr planes are then blended directly, without color conversion.
- At a scene change, the output is the nearer frame. Similarity and threshold are those of DistilDRBA's `check_scene`.
- The network does not run at a scene change or between identical frames; animation often repeats a drawing for two or three frames. If only part of the picture changes, only that part and at least 128 pixels around it (256 for 4K) are computed; the rest comes from the nearer frame.
- The network was probably trained only on SDR animation, and HDR is untested. It affects only the optical flow, not the colors.

GPU time per output frame when the whole picture moves, on an M4 Max (preliminary, measured while the GPU had other work):

| | Output | With a new source frame | Memory |
| --- | --- | --- | --- |
| 1080p | 1.4 ms | 1.7 ms | 86 MB |
| 2160p | 2.0 ms | 2.3 ms | 86 MB |

Memory includes 18 MB of weights. In three 90-frame clips of DRBA's demo video, which has much motion, computing only the changes saves 26% of the GPU time per output on average at 60 fps: 4% in the clip where the whole picture moves, 43% and 29% in the others.

## Development

Setup and commands are in the [root README](../README.md#development), with these differences:

- Until SDK 0.4.0 is released, `FLOW_SDK` must be set.
- `scripts/make-goldens.py` makes the reference pictures with PyTorch and needs uv and ffmpeg.
- Run the tests in release: `swift test -c release -Xswiftc -enable-testing`.

How it works:

- `scripts/generate.py` writes `Sources/DRBA/Resources/v2_lite.weights` from a pinned `v2_lite.pkl`, in half precision; its header describes the format. The file is committed, so building downloads nothing.
- `FrameInterpolator` keeps the features of each source frame by the frame's `index` and computes them again after a gap. Outputs between the same three frames also share the part of each block's first convolution that depends only on the features.
- `findChange` finds the changed part on the GPU, so only the next output can read it. Until it is known, the whole picture is computed.
- Convolutions multiply 8 × 8 matrices in SIMD groups; the residual ones also use Winograd's F(2×2, 3×3). Compare with the goldens after changing them.

## License

MIT, see [LICENSE](LICENSE), which includes the notices of DistilDRBA, VS-DistilDRBA, and Practical-RIFE. Only the MIT license of the DistilDRBA repository covers the weights: the author states neither a separate license for them nor the training data.
