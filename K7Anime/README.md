# k7 Anime

[Flow](https://flow.lanstar.dev) 的模組（`dev.lanstar.k7anime`）：把線條清晰的現代動畫放大 2 倍。把 [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit) 的 k7_modernAnime 的 mpv shader 改寫成 Metal，與 mpv 的輸出比對，PSNR 在 68 dB 以上。

## 使用

在 Flow 0.2.0 以上的「設定 › 模組」從 Community Modules 安裝，再到「設定 › 處理」的「後處理」清單加入 k7 Anime（即 `render.display-nodes` 的 `dev.lanstar.k7anime.upscale`）。參數為：

| 參數 | 值 |
| --- | --- |
| `variant` | `Standard`（預設，k7_modernAnime_FHD）、`DT`（k7_modernAnime_DT_FHD） |

- 兩者是同一個網路的不同權重。原作者未說明 DT 的意思；以合成圖測試，`DT` 較能抹平雜訊，模糊的邊緣則不如 `Standard` 銳利。
- 作者只以少量清晰的現代動畫訓練，不適合實拍。
- 重建 R、G、B，不只亮度。
- 畫面的寬、高都放大超過 1.2 倍時才執行。輸出不是 2 倍時，其餘由 Flow 縮放。
- 輸出限制在 0–1；HDR 未經測試。

1080p 放大到 2160p 時，每幀的 GPU 時間約為 5.0 ms（M4 Max，初步數字），中間紋理為 46 MB；兩個 `variant` 相同。

## 開發

需要 Apple Silicon、macOS 26、Swift 6.2 與 Metal Toolchain。全部檢查見[根目錄的 README](../README.md#開發)。

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 不設時使用已發行的 flow-module-sdk
scripts/make-goldens.py      # mpv 的參考輸出（需 mpv、ffmpeg）；沒有時略過與 mpv 的比對
swift test                   # 較快：swift test -c release -Xswiftc -enable-testing
../scripts/check.sh --benchmark K7Anime   # 每幀的 GPU 時間與中間紋理（1080p 放大到 2160p）
```

- `scripts/generate.py` 由 GLSL 產生 `Sources/K7Anime/Shaders/*.metal` 與 `Catalog.swift`；減少運算與分段執行的規則見 `Shared/scripts/playkit_msl.py` 的開頭。`Shared/scripts/playkit_cnn.py` 解析 mpv_PlayKit 轉換工具產生的 GLSL，格式不符即失敗。
- 不收錄 `k7_modernAnime_FHD_x2_TEX`，它是同一個網路的另一種寫法。

## 授權

MIT，見 [LICENSE](LICENSE)（含 k7_modernAnime 的授權聲明）。
