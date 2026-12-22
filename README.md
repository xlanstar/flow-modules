# Flow Modules

[Flow](https://flow.lanstar.dev) 的官方模組：由 Flow 維護、不隨 App 出貨，以[模組 SDK](https://flow.lanstar.dev/docs/module-sdk) 開發，經「設定 › 模組」的 Community Modules 安裝。

| 模組 | id | 說明 |
| --- | --- | --- |
| [Anime4K](Anime4K/) | `dev.lanstar.anime4k` | 動畫的還原與放大 |
| [ArtCNN](ArtCNN/) | `dev.lanstar.artcnn` | 動畫與插畫的亮度放大 |

## 開發

```sh
export FLOW_SDK=<Flow 的 checkout>/Packages/ModuleSDK   # 以該 checkout 的 SDK 與 flow-module；不設時用已發行的（0.3.0 起）
scripts/check.sh             # 全部模組，或指定資料夾，如 scripts/check.sh Anime4K
scripts/check.sh --benchmark # 只量每幀的 GPU 時間與中間紋理
```

CI 對每個 pull request、`main` 的 push 與每週對 Flow 的 `main` 執行同一個腳本。其 runner 沒有 Metal 4 GPU，執行 shader 的測試（含與 mpv 的比對）只在本機執行，提交前先在本機跑過；略過的項目列在最後。

## 授權

MIT，見 [LICENSE](LICENSE)；各模組另見其資料夾的 `LICENSE`（含第三方的聲明）。
