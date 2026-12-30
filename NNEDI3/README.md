# NNEDI3

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.nnedi3`）：以小型類神經網路把亮度放大 2 倍，邊緣與斜線平滑而少鋸齒。把 [bjin/mpv-prescalers](https://github.com/bjin/mpv-prescalers) 的 mpv shader 改寫成 Metal，與 mpv 的輸出比對，放大 2 倍時 PSNR 在 76 dB 以上；全用 32 位元計算也只到 78 至 79 dB，其餘應是輸出以半精度儲存的捨入。

## 使用

在 Flow 0.2.0 以上的「設定 › 模組」從 Community Modules 安裝，再到「設定 › 處理」的「後處理」清單加入 NNEDI3（即 `render.display-nodes` 的 `dev.lanstar.nnedi3.upscale`）。參數為：

| 參數 | 值 |
| --- | --- |
| `neurons` | `16`、`32`（預設）、`64`、`128`、`256`；加倍時 GPU 時間約加倍，畫質只略為提升 |
| `window` | 網路讀取的範圍：`8x4`（預設）、`8x6`（GPU 時間約 1.5 倍） |

- 輸出保留原有的取樣，但位置偏移半個像素，由 Flow 的縮放移回。預設的 bilinear 會因此柔化畫面：剛好放大 2 倍時，每個像素是相鄰 2 × 2 個的平均。建議把 `render.scale` 改為較銳利的 `auto`。上述的 PSNR 是移回之前的比對，不含這項柔化。
- 只放大亮度；色度由 Flow 以 bilinear 放大到新的尺寸。RGB 來源沒有亮度平面，不執行。
- 寬、高各自放大超過約 1.41 倍時才加倍，通常兩者一起；像素不是正方形時可能只有一邊。輸出不是 2 倍時，其餘由 Flow 縮放。

1080p 放大到 2160p 時，每幀的 GPU 時間（M4 Max 實測，暫定值，量測時 GPU 另有負載）；中間紋理皆為 1.4 MB：

| `neurons` | `8x4` | `8x6` |
| --- | --- | --- |
| 16 | 1.1 ms | 1.9 ms |
| 32 | 2.3 ms | 3.4 ms |
| 64 | 4.4 ms | 6.4 ms |
| 128 | 8.5 ms | 12.6 ms |
| 256 | 16.9 ms | 25.0 ms |

M1 依 GPU 運算速度換算約為 6 倍，未實測。來不及時 Flow 會自動略過。

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark NNEDI3   # 每幀的 GPU 時間與中間紋理（1080p 放大到 2160p）
```

- `scripts/generate.py` 由上游的權重檔產生 `Sources/NNEDI3/Shaders/Weights.h`；kernel 是手寫的 `NNEDI3.metal` 與 `Network.h`。
- 放大後的畫面偏移半個像素（`//!OFFSET`），由 `NodeSpec.offset` 交給 Flow 的縮放修正。mpv 以 `--scale=bilinear` 縮放時會漏掉這半個像素，比對時的處理見 `scripts/make-goldens.py`。

## 授權

整個模組為 GPL-3.0-or-later，與 repository 的 MIT 不同：上游 mpv-prescalers 雖以 LGPL 發布，權重卻來自 Kevin Stone（tritical）以 GPL 授權的 nnedi3 濾鏡。全文與聲明見 [LICENSE](LICENSE)；`Shared/` 的程式碼仍可依 MIT 使用。
