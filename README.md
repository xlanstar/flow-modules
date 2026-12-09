# Anime4K for Flow

[Flow](https://flow.lanstar.dev) 的第三方模組（`dev.lanstar.anime4k`）：把 [Anime4K](https://github.com/bloc97/Anime4K) v4.0.1（commit `4029bf7`，MIT）的 mpv GLSL 改寫成 Metal Shading Language，以 Display Graph 節點（`display.node.metal4`）執行。啟用即套用 Anime4K 的 Mode A（HQ）：Clamp_Highlights → Restore_CNN_VL → Upscale_CNN_x2_VL → AutoDownscalePre_x2 → AutoDownscalePre_x4 → Upscale_CNN_x2_M；沒有設定，之後加模式選擇。

## 內容

- `Shaders/`：每個 CNN shader 一個 `.metal`（由 `scripts/generate.py` 產生，權重為常數、算術 float、中間紋理 `rgba16Float` 同 mpv），`ClampHighlights.metal`、`Resample.metal`（AutoDownscalePre）為手寫，`Anime4K.h` 為共用的取樣；SDK 的 `FlowModuleShaders` 編成 `Anime4K.metallib`。每個 pass 一個 kernel：讀的紋理在 texture 0 起，輸出在其後，一個 thread 寫一個像素。
- `Sources/Anime4K/Catalog.swift`（產生）：每個 shader 的 pass、`//!HOOK`、讀的紋理、`//!SAVE`、輸出尺寸（`//!WIDTH`／`//!HEIGHT`）與 `//!WHEN`，以及官方模式（A、B、C、A+A、B+B、C+A，HQ 與 Fast）。
- `scripts/anime4k.py`：來源版本、各檔的 SHA-256 與模式；原始 `.glsl` 下載到 `tmp/`，不提交。

涵蓋官方模式用到的 23 個 shader：`Clamp_Highlights`、`Restore_CNN_{S,M,L,VL,UL}`、`Restore_CNN_Soft_{S,M,L,VL,UL}`、`Upscale_CNN_x2_{S,M,L,VL,UL}`、`Upscale_Denoise_CNN_x2_{S,M,L,VL,UL}`、`AutoDownscalePre_x2`、`AutoDownscalePre_x4`。

## 安裝與建置

需要 Apple Silicon、macOS 26、Swift 6.2，以及支援 `display.node.metal4` 的 Flow 與 `flow-module`（SDK 0.3.0 以上，`flow-module --version`）。

```sh
flow-module build            # → .build/flow-module/dev.lanstar.anime4k-0.1.0.flowmodule（含 Anime4K.metallib）
flow-module verify .build/flow-module/dev.lanstar.anime4k-0.1.0.flowmodule
flow-module install .build/flow-module/dev.lanstar.anime4k-0.1.0.flowmodule   # 或在 Finder 開啟
```

## 節點

每個 shader 一個節點，依模式順序註冊，同 mpv 的 `glsl-shaders`；Mode A 共 7 個（Clamp_Highlights 在 `main` 與 `pre-kernel` 各一個）。shader 的每個 pass 是節點內的一次 dispatch，中間結果放在 Flow 配置的 scratch 紋理（不再被讀的由後面的 pass 重用，如 Restore_CNN_UL 的 24 張只要 15 張）。`configure` 依 `//!WHEN`、`//!WIDTH`／`//!HEIGHT` 決定輸出或略過（如 1x 時不放大）；Clamp_Highlights 的 STATSMAX 以 `savedTexture` 存成 `dev.lanstar.anime4k.Clamp_Highlights.STATSMAX`，`pre-kernel` 的節點以 `bindings` 讀取。入口在 `Sources/Anime4K/Anime4KModule.swift`，節點在 `Anime4KShaderNode.swift`。

## 驗證

```sh
scripts/generate.py          # 重新產生 Shaders/ 與 Catalog.swift
scripts/make-goldens.py      # mpv 的參考輸出寫到 goldens/（不提交；需 mpv、ffmpeg）
swift test
```

- `GoldenTests`：以一般 Metal compute 依 mpv 的 hook 順序執行 kernel，與 mpv gpu-next 對同一張圖的 16-bit 截圖比對 R'G'B' 的 PSNR（門檻 40 dB）：每個 shader 單獨、每個官方模式在 1x、1.5x、2x、3x、4x。
- `NodeGoldenTests`：模組的節點經 `FlowModuleSDKTesting` 的 `TestHost` 依 Flow 的規則在 GPU 執行；Mode A 的每個 shader 與整個模式（1x～4x）同樣與 mpv 比對。
- `ModuleTests`：註冊順序、descriptor、`configure` 的略過與尺寸、`encode` 不配置記憶體、停用後釋放。

沒有 `goldens/` 時略過與 mpv 比對的測試。

## 依賴

`Dependencies/flow-module-sdk` 是指到 `../flow/Packages/ModuleSDK` 的 symlink（同 SDK 文件「以本機的 SDK 開發」），`flow-module-sdk` 發行含 scratch 紋理的版本後改為其 URL。

## 授權

MIT，見 [LICENSE](LICENSE)（含 Anime4K 的授權聲明；AutoDownscalePre 為 public domain）。
