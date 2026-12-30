# Ani4K & AniSD

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.ani4k`）：把動畫的亮度放大 2 倍。把 Sirosky 以 [ArtCNN](https://github.com/Artoriuz/ArtCNN) C4F32 架構訓練的 [Ani4K v2](https://github.com/Sirosky/Upscale-Hub/releases/tag/Ani4k-v2-ArtCNN) 與 [AniSD](https://github.com/Sirosky/Upscale-Hub/releases/tag/AniSD-ArtCNN) 的 mpv shader 改寫成 Metal，與 mpv 的輸出比對，PSNR 在 58 dB 以上（不計只有幾個像素的測試圖，最低 56 dB）。

**權重為 CC BY-NC 4.0，不可用於商業用途**，見[授權](#授權)。

## 使用

不在 Community Modules：在 Flow 0.2.0 以上安裝 `.flowmodule`，或[從原始碼建置](#開發)。再到「設定 › 處理」的「後處理」清單加入 Ani4K & AniSD（即 `render.display-nodes` 的 `dev.lanstar.ani4k.upscale`）。參數為：

| 參數 | 值 |
| --- | --- |
| `model` | `Ani4K v2`（預設，現代的 HD 動畫，從藍光到品質差的網路版本）、`AniSD`（SD 與 DVD 的動畫，清理並去模糊） |

- 只重建亮度；色度由 Flow 以 bilinear 放大到新的尺寸。RGB 來源沒有亮度平面，不執行。
- 畫面的寬、高都放大超過 1.2 倍時才執行（同 [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit)，原作沒有條件）。輸出不是 2 倍時，其餘由 Flow 縮放。
- 畫面外的值為 0，同訓練時與原作的 compute shader（`_CMP`）；原作的 fragment shader 則重複最外的像素，因此最外 7 個來源像素的結果與它不同。
- HDR 未經測試。

1080p 放大到 2160p 時，每幀的 GPU 時間與中間紋理（初步數字，量測時 GPU 有其他負載）：

| | M4 Max（實測） | 記憶體 |
| --- | --- | --- |
| `Ani4K v2` | 12.0 ms | 90 MB |
| `AniSD` | 11.9 ms | 90 MB |

與 ArtCNN 的 `HQ` 相同，建議用於 Max 級的 GPU。來不及時 Flow 會自動略過。

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
flow-module build            # 建置 .flowmodule
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark Ani4K   # 每幀的 GPU 時間與中間紋理（1080p 放大到 2160p）
```

- `scripts/generate.py` 由 GLSL 產生 `Sources/Ani4K/Shaders/*.metal` 與 `Catalog.swift`；與 ArtCNN 共用的規則見 `Shared/scripts/artcnn_msl.py`。

## 授權

`MIT AND CC-BY-NC-4.0`，全文與聲明見 [LICENSE](LICENSE)：

- **權重**（`Sources/Ani4K/Shaders/*.metal` 的數值）：Sirosky，[CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/)，已轉成半精度的 Metal 常數。須標示作者，**不可用於商業用途**；含權重的整個模組亦同。
- **程式碼**：MIT，含 ArtCNN 架構（Joao Chrisostomo）的聲明。
