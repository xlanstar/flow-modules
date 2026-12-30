# Snapdragon GSR & QuickSRNet

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.snapdragon-gsr`）：Qualcomm 公開的兩種放大方法，速度快的 [Snapdragon GSR](https://github.com/SnapdragonGameStudios/snapdragon-gsr) 1 與類神經網路 [QuickSRNet](https://github.com/quic/aimet-model-zoo/blob/develop/aimet_zoo_torch/quicksrnet/QuickSRNet.md)。把 [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit) 的 mpv shader 改寫成 Metal，並與 mpv 的輸出比對。非 Qualcomm 的產品，亦未經其認可。

## 使用

在 Flow 0.2.0 以上的「設定 › 模組」從 Community Modules 安裝，再到「設定 › 處理」的「後處理」清單加入（即 `render.display-nodes`）。

**Snapdragon GSR**（`dev.lanstar.snapdragon-gsr.sgsr`）一次放大到輸出的大小，並銳化邊緣。寬、高都放大時才執行。

| 參數 | 值 |
| --- | --- |
| `variant` | `RGB`（預設，依 G 銳化 R、G、B）、`Luma`（只處理亮度，色度由 Flow 以 bilinear 放大；RGB 來源不執行） |
| `sharpness` | 銳化的強度，1–8，預設 2 |
| `threshold` | 相鄰像素相差多少才算邊緣，0–32（以 8-bit 計），預設 8；越小，銳化的範圍越大 |

**QuickSRNet**（`dev.lanstar.snapdragon-gsr.quicksrnet`）以自然影像訓練，重建 R、G、B。

| 參數 | 值 |
| --- | --- |
| `model` | `Small`（預設）、`Medium`（1.8 至 2.3 倍的 GPU 時間） |

- 依輸出的大小自動選擇倍率：寬、高都放大超過 1.2 倍時為 2 倍，超過 2.2 倍時為 3 倍，超過 3.2 倍時為 4 倍，其餘由 Flow 縮放；1.2 倍以下不執行。
- 輸出限制在 0–1；Snapdragon GSR 則不限制未銳化的像素。

兩者的 HDR 均未經測試。

放大到 2160p 時，每幀的 GPU 時間與中間紋理（M4 Max 實測，初步數據，在 GPU 有其他負載的機器上取最小值）：

| | 來源 | GPU 時間 | 記憶體 |
| --- | --- | --- | --- |
| Snapdragon GSR | 1080p | 0.3 ms | 無 |
| QuickSRNet `Small` | 1080p | 10.1 ms | 90 MB |
| | 720p | 5.5 ms | 118 MB |
| | 540p | 4.5 ms | 66 MB |
| QuickSRNet `Medium` | 1080p | 23 ms | 90 MB |
| | 720p | 11 ms | 118 MB |
| | 540p | 8 ms | 66 MB |

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark SnapdragonGSR   # 每幀的 GPU 時間與中間紋理
```

- Snapdragon GSR 手寫於 `Sources/SnapdragonGSR/Shaders/SGSR.metal`。`scripts/generate.py` 由 GLSL 產生 QuickSRNet 的 `Shaders/QuickSRNet_*.metal` 與 `Catalog.swift`；解析與改寫的規則見 `Shared/scripts/playkit_cnn.py` 與 `playkit_msl.py` 的開頭。
- Snapdragon GSR 掛在 `main`（`Luma` 為 `plane(luma)`），與 mpv 相同，讀到的是來源的轉換函數。`scale` 的 sampler 可併入 Flow 的 pass，但 Flow 不執行清單項目在 `scale` 的節點，且該處預設為 sigmoid，邊緣門檻的意義不同。
- 與 mpv 的 PSNR：
  - Snapdragon GSR 在 62 dB 以上。3 倍時有一部分像素正好落在來源像素的中心，mpv 取哪一側由捨入決定，連同這些像素為 45 dB；此處固定取同一側，GLSL 也這樣改時為 67 dB 以上。
  - QuickSRNet 為 49 至 56 dB。有些權重大到 28 而互相抵銷，mpv 以半精度計算，自己與 64 位元計算的結果也只有 49.5 至 54.6 dB（8-bit 來源、輸出為網路的倍率，見 `scripts/measure-precision.py`），完全精確的改寫在此也到不了 55 dB。此處以單精度加總，與 GLSL 改為單精度的 mpv 相比為 57 dB 以上。
- 不收錄：
  - `QCOM_SGEDS_ms_RT`：它在放大後讀取放大前的畫面，需要畫面在輸出中的位置與旋轉，SDK 未提供。
  - QuickSRNet 的 1.5 倍：網路的形式不同，而 2 倍從 1.2 倍起就執行。
  - QuickSRNet Large：mpv_PlayKit 沒有。

## 授權

MIT，見 [LICENSE](LICENSE)（含 Snapdragon GSR 與 QuickSRNet 的 BSD 3-Clause 授權聲明）。
