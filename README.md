# Flow Modules

[Flow](https://flow.lanstar.dev) 的官方模組：由 Flow 維護、不隨 App 出貨，以[模組 SDK](https://flow.lanstar.dev/docs/module-sdk) 開發，經「設定 › 模組」的 Community Modules 安裝。

| 模組 | id | 說明 | 授權 |
| --- | --- | --- | --- |
| [Ani4K & AniSD](Ani4K/) | `dev.lanstar.ani4k` | 動畫的亮度放大；不在 Community Modules，須自行安裝 | MIT；權重為 CC BY-NC 4.0，**不可用於商業用途** |
| [Anime4K](Anime4K/) | `dev.lanstar.anime4k` | 動畫的還原與放大 | MIT |
| [ArtCNN](ArtCNN/) | `dev.lanstar.artcnn` | 動畫與插畫的亮度放大 | MIT |
| [DRBA](DRBA/) | `dev.lanstar.drba` | 把動畫補格到 60 或 120 fps；需要 Flow 0.2.0 之後的版本 | MIT |
| [FSRCNNX](FSRCNNX/) | `dev.lanstar.fsrcnnx` | 實拍與動畫的亮度放大 | LGPL-3.0-or-later |
| [k7 Anime](K7Anime/) | `dev.lanstar.k7anime` | 線條清晰的現代動畫的放大 | MIT |
| [NNEDI3](NNEDI3/) | `dev.lanstar.nnedi3` | 亮度放大，邊緣平滑而少鋸齒 | GPL-3.0-or-later |
| [Snapdragon GSR & QuickSRNet](SnapdragonGSR/) | `dev.lanstar.snapdragon-gsr` | 快速的放大與銳化，及自然影像的放大 | MIT 與 BSD-3-Clause |

## 開發

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 以該 checkout 的 SDK 與 flow-module；不設時用已發行的
scripts/check.sh             # 全部模組，或指定資料夾，如 scripts/check.sh Anime4K
scripts/check.sh --benchmark # 只量每幀的 GPU 時間與中間紋理
```

CI 對每個 pull request、`main` 的 push 與每週以 Flow 的 `main` 與已發行的 SDK 各執行一次同一個腳本。其 runner 沒有 Metal 4 GPU，執行 shader 的測試（含與 mpv 的比對）只在本機執行，提交前先在本機跑過；略過的項目列在最後。

## 發行

1. 更新模組的 `flowmodule.json` 的 `version`，跑過 `scripts/check.sh`。
2. 在乾淨的 checkout 以已發行的 SDK 與 `flow-module` 執行 `flow-module build`，附到 tag `<模組>-v<version>` 的 release；`.dSYM` 自行保存。
3. 在 Flow 的 `community/modules.json` 更新該模組並部署官網，使用者才看得到新版本。

## 授權

除[上表](#flow-modules)另有註明的模組外為 MIT，見 [LICENSE](LICENSE)；各模組見其資料夾的 `LICENSE`（含第三方的聲明）與 `LICENSE.txt`（建置時連結的 `flow-module-sdk`，Apache-2.0）。
