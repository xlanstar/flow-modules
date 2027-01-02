# Flow Modules

Official modules for [Flow](https://flow.lanstar.dev). Flow maintains them but does not ship them with the app. They are built with the [module SDK](https://flow.lanstar.dev/docs/module-sdk).

| Module | id | Description | License |
| --- | --- | --- | --- |
| [Ani4K & AniSD](Ani4K/) | `dev.lanstar.ani4k` | Upscales the luma of animation. Not in Community Modules; install it yourself | MIT; weights CC BY-NC 4.0, **no commercial use** |
| [Anime4K](Anime4K/) | `dev.lanstar.anime4k` | Restores and upscales animation | MIT |
| [ArtCNN](ArtCNN/) | `dev.lanstar.artcnn` | Upscales the luma of animation and illustrations | MIT |
| [DRBA](DRBA/) | `dev.lanstar.drba` | Interpolates animation to 60 or 120 fps. Needs a Flow version after 0.2.0 | MIT |
| [FSRCNNX](FSRCNNX/) | `dev.lanstar.fsrcnnx` | Upscales the luma of live action and animation | LGPL-3.0-or-later |
| [k7 Anime](K7Anime/) | `dev.lanstar.k7anime` | Upscales modern animation with clean lines | MIT |
| [NNEDI3](NNEDI3/) | `dev.lanstar.nnedi3` | Upscales luma with smooth edges and little aliasing | GPL-3.0-or-later |
| [Snapdragon GSR & QuickSRNet](SnapdragonGSR/) | `dev.lanstar.snapdragon-gsr` | Fast upscaling with sharpening, and upscaling of natural images | MIT and BSD-3-Clause |

## Installation

Unless its README says otherwise, a module needs Flow 0.2.0 or later:

1. Install it from Community Modules in **Settings › Modules**.
2. Add it in **Settings › Processing**, to the list its README names.

## Development

Needs Apple Silicon, macOS 26, Swift 6.2, and the Metal Toolchain.

```sh
# Use the SDK and flow-module of a Flow checkout. Unset: the released ones.
export FLOW_SDK=<Flow checkout>/Packages/ModuleSDK

# In a module's folder
flow-module build         # builds the .flowmodule
scripts/make-goldens.py   # reference pictures; needs mpv and ffmpeg. Without them, comparisons are skipped
swift test                # faster: swift test -c release -Xswiftc -enable-testing

# In the root folder; all modules, or only those given, such as Anime4K
scripts/check.sh [<module>...]               # all checks
scripts/check.sh --benchmark [<module>...]   # only GPU time per frame and memory of intermediate textures
```

CI runs `scripts/check.sh` on every pull request, on every push to `main`, and weekly, once with the SDK of Flow's `main` and once with the released one. Its runners have no Metal 4 GPU, so tests that run shaders, such as the comparisons with mpv, only run locally: run the script before committing. It lists skipped tests at the end.

## Releasing

1. Raise `version` in the module's `flowmodule.json` and run `scripts/check.sh`.
2. In a clean checkout, run `flow-module build` with the released SDK and `flow-module`. Attach the result to a release tagged `<module>-v<version>`, and keep the `.dSYM` yourself.
3. Update the module in Flow's `community/modules.json` and deploy the website. Only then do users see the new version.

## License

MIT, see [LICENSE](LICENSE), except for the modules marked otherwise [above](#flow-modules). Each module's folder has its `LICENSE`, with third-party notices, and `LICENSE.txt` for `flow-module-sdk` (Apache-2.0), which is linked into the build.
