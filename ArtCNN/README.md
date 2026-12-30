# ArtCNN

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.artcnn`）：把動畫與插畫的亮度放大 2 倍。把 [ArtCNN](https://github.com/Artoriuz/ArtCNN) 的 mpv shader（同 v1.6.2）改寫成 Metal，與 mpv 的輸出比對，PSNR 在 55 dB 以上，差異大多來自 mpv 自己的捨入。

## 使用

在 Flow 0.2.0 以上的「設定 › 模組」從 Community Modules 安裝，再到「設定 › 處理」的「後處理」清單加入 ArtCNN（即 `render.display-nodes` 的 `dev.lanstar.artcnn.upscale`）。參數為：

| 參數 | 值 |
| --- | --- |
| `quality` | `HQ`（C4F32，細節與線條較準，約 4 倍的 GPU 時間）、`Fast`（預設，C4F16） |
| `variant` | `Neutral`（預設，忠於來源）、`Denoise + Sharpen`（DS，降噪並銳化）、`Denoise + Soften`（DN，降噪並柔化） |

- 只重建亮度；色度由 Flow 以 bilinear 放大到新的尺寸。RGB 來源沒有亮度平面，不執行。
- 畫面的寬、高都放大超過 1.3 倍時才執行。輸出不是 2 倍時，其餘由 Flow 縮放。
- 網路以 8-bit 的動畫與插畫訓練，HDR 未經測試。

1080p 放大到 2160p 時，每幀的 GPU 時間與中間紋理：

| | M4 Max（實測） | M1（估計） | 記憶體 |
| --- | --- | --- | --- |
| `Fast` | 2.9 ms | 約 18 ms | 45 MB |
| `HQ` | 11.8 ms | 約 74 ms | 90 MB |

估計為依 GPU 運算速度換算，未在 M1 上執行：基本款的 M1 適合以 `Fast` 播放 24、30 fps；`HQ` 建議用於 Max 級的 GPU。來不及時 Flow 會自動略過。

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark ArtCNN   # 每幀的 GPU 時間與中間紋理（1080p 放大到 2160p）
```

- `scripts/generate.py` 由 GLSL 產生 `Sources/ArtCNN/Shaders/*.metal` 與 `Catalog.swift`；合併卷積、畫面邊緣與分段執行的規則見 `Shared/scripts/artcnn_msl.py` 的開頭。
- 只收錄穩定的 C4F16、C4F32 與其 DS、DN；要加時列入 `scripts/artcnn.py` 的 `FILES`。

## 授權

MIT，見 [LICENSE](LICENSE)（含 ArtCNN 的授權聲明）。
