# Flow Modules

Flow 的官方模組，每個資料夾一個模組，各有自己的 package、`flowmodule.json`、`LICENSE` 與版本。設計見 Flow repository 的 `docs/architecture/modules.md#官方模組`，SDK 見其 `docs/module-sdk.md`。

## Conventions

- 模組 id 為 `dev.lanstar.<名稱>`；元件、節點類型與 Property 的 id 以模組 id 加 `.` 開頭
- 只用模組 SDK 的公開 API；缺的能力補在 Flow 的 SDK，不在此繞過
- `encode` 在 Render 執行緒每幀執行：不可阻塞、上鎖或配置記憶體
- 兩個以上的模組用到的程式碼與腳本才移到 `Shared/`，且不為個別模組加旗標；`Sources/`、`Shaders/`、`Tests/` 以 symlink 編進各模組自己的 target（類別因此不同名），改動後檢查全部模組；改了 `Shared/Sources/` 或 `Shared/Shaders/`，受影響而已發行的模組都要出新版本
- 產生的檔案只改產生它的腳本；下載的原始 shader 與參考圖不提交
- 收錄第三方 shader 或模型前確認授權，並在該模組的 `LICENSE` 附上聲明；`LICENSE.txt` 是指向 `Shared/LICENSE-flow-module-sdk.txt` 的 symlink，兩者都會打包
- 提交前執行 `scripts/check.sh [模組]`（同 CI，但含需要 GPU 的測試；`FLOW_SDK` 見 README）；有 `goldens/` 腳本的模組先產生，否則略過比對
- 測試依能力略過並註明原因，不看是否在 CI
- 文件跟註解必須簡短；實作註解只寫 Why
