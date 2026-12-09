# Anime4K for Flow

[Flow](https://flow.lanstar.dev) 的第三方模組（`dev.lanstar.anime4k`）：把 [Anime4K](https://github.com/bloc97/Anime4K) v4.0.1（commit `4029bf7`，MIT）的 mpv GLSL 改寫成 Metal Shading Language。目前只有 shader 與驗證；之後以 Display Graph 節點（`display.node.metal4`）註冊。

## 內容

- `Shaders/`：每個 CNN shader 一個 `.metal`（由 `scripts/generate.py` 產生，權重為常數、算術 float、中間紋理 `rgba16Float` 同 mpv），`ClampHighlights.metal`、`Resample.metal`（AutoDownscalePre）為手寫，`Include/Anime4K.h` 為共用的取樣。每個 pass 一個 kernel：讀的紋理在 texture 0 起，輸出在其後，一個 thread 寫一個像素。
- `Sources/Anime4K/Catalog.swift`（產生）：每個 shader 的 pass、`//!HOOK`、讀的紋理、`//!SAVE`、輸出尺寸（`//!WIDTH`／`//!HEIGHT`）與 `//!WHEN`，以及官方模式（A、B、C、A+A、B+B、C+A，HQ 與 Fast）。
- `scripts/anime4k.py`：來源版本、各檔的 SHA-256 與模式；原始 `.glsl` 下載到 `tmp/`，不提交。

涵蓋官方模式用到的 23 個 shader：`Clamp_Highlights`、`Restore_CNN_{S,M,L,VL,UL}`、`Restore_CNN_Soft_{S,M,L,VL,UL}`、`Upscale_CNN_x2_{S,M,L,VL,UL}`、`Upscale_Denoise_CNN_x2_{S,M,L,VL,UL}`、`AutoDownscalePre_x2`、`AutoDownscalePre_x4`。

## 驗證

```sh
scripts/generate.py          # 重新產生 Shaders/ 與 Catalog.swift
scripts/make-goldens.py      # mpv 的參考輸出寫到 goldens/（不提交；需 mpv、ffmpeg）
swift test
```

測試以一般 Metal compute 依 mpv 的 hook 順序執行 kernel，與 mpv gpu-next 對同一張圖的 16-bit 截圖比對 R'G'B' 的 PSNR（門檻 40 dB）：每個 shader 單獨、每個官方模式在 1x、1.5x、2x、3x、4x。沒有 `goldens/` 時略過該測試。

## 依賴

節點實作時依賴 Flow 的 `FlowModuleSDK`，先用本機路徑 `../flow/Packages/ModuleSDK`，之後改為 `flow-module-sdk` 的發行版本。`Plugins/MetalLibraryPlugin` 把 `Shaders/` 編成 `Anime4K.metallib`，SDK 提供同樣的 plugin 後改用它。

## 授權

MIT，見 [LICENSE](LICENSE)（含 Anime4K 的授權聲明；AutoDownscalePre 為 public domain）。
