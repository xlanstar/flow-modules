# DRBA

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.drba`）：在影片的畫格之間補出中間的畫格，讓動作更順。把 [DistilDRBA](https://github.com/routineLife1/DistilDRBA) 的 v2_lite（`db51bde`）改寫成 Metal，與 PyTorch 的輸出比對，PSNR 在 62 dB 以上，差異來自半精度。

## 使用

需要支援 `frame.node.window` 的 Flow，即 0.2.0 之後的下一版；0.2.0 不會安裝它。在「設定 › 模組」從 Community Modules 安裝，再到「設定 › 處理」的「預先處理」清單加入 DRBA（即 `render.frame-nodes` 的 `dev.lanstar.drba.interpolate`）。參數為：

| 參數 | 值 |
| --- | --- |
| `rate` | `60 fps`（預設）、`120 fps`、`2x`（來源的 2 倍） |

- `60 fps` 與 `120 fps` 依來源決定是否除以 1.001：23.976 fps 補成 59.94 fps，24 fps 補成 60 fps。
- 來源的畫格率不明，或目標不到它的 1.5 倍（如 50 fps 補成 60 fps）時不執行。
- 只算 Y'CbCr 的 4:2:0、4:2:2 與 4:4:4（8、10-bit）；RGB 與灰階來源不執行。
- 光流在畫面的 1/4 上計算（短邊超過 1440 時為 1/8），再直接混合原始的 Y'、Cb、Cr 平面，不轉換色彩。
- 兩格之間是場景切換時，輸出較近的一格（相似度與門檻同 DistilDRBA 的 `check_scene`）。
- 前後兩格沒有變化（動畫常把同一張畫重複兩、三格）或中間是場景切換時，不執行網路；只有局部變化時，只計算變化處與周圍 128 像素以上（4K 為 256），其餘沿用較近的一格。
- 網路可能只以 SDR 動畫訓練，HDR 未經測試；它只影響光流，不影響顏色。

整張畫面都在動時，每張輸出的 GPU 時間（M4 Max，初步數字：量測時 GPU 另有負載）與記憶體：

| | 輸出 | 含一張新的來源畫格 | 記憶體 |
| --- | --- | --- | --- |
| 1080p | 1.4 ms | 1.7 ms | 86 MB |
| 2160p | 2.0 ms | 2.3 ms | 86 MB |

記憶體含權重的 18 MB。DRBA 示範影片（動作多）的三段各 90 格，平均每張輸出比每次都算整張少用 26% 的 GPU 時間（60 fps）；全畫面都在動的一段少 4%，另兩段少 43% 與 29%。

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # SDK 0.4.0 發行前必須設定
scripts/make-goldens.py      # PyTorch 的參考輸出（需 uv、ffmpeg）；沒有時略過比對
swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark DRBA   # GPU 時間與記憶體
```

- `scripts/generate.py` 由固定版本的 `v2_lite.pkl` 產生 `Sources/DRBA/Resources/v2_lite.weights`（半精度，格式見其開頭）；檔案隨 repository 提交，不需下載即可建置。
- `FrameInterpolator` 以畫格的 `index` 保留每張來源畫格的特徵，跳號即重新計算；相同三格之間的輸出另共用各區塊第一層卷積中只與特徵有關的部分。
- 變化處由 `findChange` 在 GPU 上找，下一張輸出才讀得到；還不知道時計算整張。
- 卷積以 SIMD group 的 8 × 8 矩陣相乘，殘差卷積另用 Winograd F(2×2, 3×3)；改動後比對 goldens。

## 授權

MIT，見 [LICENSE](LICENSE)（含 DistilDRBA、VS-DistilDRBA 與 Practical-RIFE 的授權聲明）。權重只由 DistilDRBA repository 的 MIT 授權涵蓋：作者沒有另外說明權重的授權，也沒有說明訓練資料。
