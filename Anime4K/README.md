# Anime4K

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.anime4k`）：還原並放大動畫。把 [Anime4K](https://github.com/bloc97/Anime4K) v4.0.1 的 mpv shader 改寫成 Metal，與 mpv 的輸出比對，PSNR 在 60 dB 以上。

## 使用

在 `render.display-nodes` 加入 Anime4K（`dev.lanstar.anime4k.mode`），參數為：

| 參數 | 值 |
| --- | --- |
| `mode` | `A`（預設，模糊或壓縮痕跡明顯，如多數 1080p 動畫）、`B`（輕微模糊、有振鈴或鋸齒，如多數 720p 動畫）、`C`（幾乎沒有劣化）；`A+A`、`B+B`、`C+A` 放大後再還原一次，更銳利，只適合放大 2 倍以上 |
| `quality` | `HQ`（預設）、`Fast` |

即 Anime4K [官方的 12 種組合](https://github.com/bloc97/Anime4K/blob/v4.0.1/GLSL_Instructions.md)。可加入多次，各自獨立。畫面不需放大時只還原。1080p 放大到 2160p 每幀的 GPU 時間（M4 Max）：HQ 為 3～9 ms，Fast 為 1～4 ms。

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。SDK 0.3.0 發行前只能以 Flow 的 checkout 建置，並使用由該 checkout 建置的 `flow-module`：

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
swift run Anime4KBenchmark   # 各模式每幀的 GPU 時間；參數為來源高度、輸出高度、幀數
flow-module build && flow-module verify && flow-module test
```

- `scripts/generate.py` 由 GLSL 產生 `Sources/Anime4K/Shaders/` 的 CNN 與 `Catalog.swift`；合併 pass 的規則見其開頭。`ClampHighlights.metal` 與 `Resample.metal`（AutoDownscalePre）為手寫。
- 每個 shader 在每個 hook 為一個節點，順序同 mpv 的 `glsl-shaders`；依輸出尺寸不需要的由 `configure` 略過。
- 只收錄官方組合用到的 shader；其他大小（L、UL 等）不在內，要加時列入 `scripts/anime4k.py` 的 `FILES` 與 `_modes`。

## 授權

MIT，見 [LICENSE](LICENSE)（含 Anime4K 的授權聲明；AutoDownscalePre 為 public domain）。
