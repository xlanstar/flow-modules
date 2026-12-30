# FSRCNNX

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.fsrcnnx`）：把亮度放大 2 倍，適合實拍與動畫。把 [FSRCNNX](https://github.com/igv/FSRCNN-TensorFlow/releases/tag/1.1) 1.1 與 [FSRCNNX-Distort](https://github.com/HelpSeeker/FSRCNN-TensorFlow/releases/tag/1.2_distort) 1.2 的 mpv shader 改寫成 Metal，與 mpv 的輸出比對，PSNR 在 62 dB 以上。

## 使用

在 Flow 0.2.0 以上的「設定 › 模組」從 Community Modules 安裝，再到「設定 › 處理」的「後處理」清單加入 FSRCNNX（即 `render.display-nodes` 的 `dev.lanstar.fsrcnnx.upscale`）。參數 `model` 為：

| 值 | shader | 適合 |
| --- | --- | --- |
| `HQ` | 16-0-4-1 | 一般影片，細節較準，約 5 倍的 GPU 時間 |
| `HQ Distort` | 16-0-4-1_distort | 壓縮痕跡明顯的低畫質影片；較不銳利 |
| `HQ Anime Distort` | 16-0-4-1_anime_distort | 同上，用於動畫；去除更多，也損失更多細節 |
| `Fast`（預設） | 8-0-4-1 | 一般影片 |
| `Fast LineArt` | 8-0-4-1_LineArt | 線條為主的動畫與插畫；自然畫面會像油畫 |

- 只重建亮度；色度由 Flow 以 bilinear 放大到新的尺寸。RGB 來源沒有亮度平面，不執行。
- 畫面的寬、高都放大超過 1.3 倍（`Distort` 為 1.4 倍）時才執行，同原 shader。輸出不是 2 倍時，其餘由 Flow 縮放。
- HDR 未經測試。

1080p 放大到 2160p 時，每幀的 GPU 時間與中間紋理（初步數據，在 GPU 有其他負載的機器上取最小值）：

| | M4 Max（實測） | 記憶體 |
| --- | --- | --- |
| `Fast` | 0.7 ms | 34 MB |
| `HQ` | 3.6 ms | 68 MB |

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark FSRCNNX   # 每幀的 GPU 時間與中間紋理（1080p 放大到 2160p）
```

- `scripts/generate.py` 由 GLSL 產生 `Sources/FSRCNNX/Shaders/x2_*.metal` 與 `Catalog.swift`；合併 pass、一次算兩列與分段執行的規則見其開頭。
- shader 的來源與 SHA-256 列在 `scripts/fsrcnnx.py`。LineArt 版在 igv 該次發行的 `checkpoints_params.7z` 內。

## 授權

LGPL-3.0-or-later，見 [LICENSE](LICENSE)（含 LGPL、GPL 全文）：igv 的 shader 採此授權，改寫後的模組也須如此。`Distort` 兩個版本由 HelpSeeker 訓練，程式碼來自 igv；檔案本身沒有授權聲明，其 repository 為 MIT，改寫後同樣以 LGPL 散布。`Shared/` 的程式碼仍為 MIT。
