# App Store 截圖

- `screenshots/`：上傳到 App Store Connect **App Screenshots** 的八張，依檔名 01–08 排序。每張 **1206 × 2622 px、RGB、不含 alpha**（iPhone 6.1" / 6.3"）。這組是靜態截圖，不是影片 App Preview。
- 同時輸出一半大小的同一組到 `website/assets/screens/`，給網站和 repo README 用。
- `overview.png`：八張的總覽，僅供檢查，不上傳。
- `character-fit.png`：每個放角色的位置都放進全部角色（可以放蛋的地方也放兩顆蛋），看有沒有跑版，不上傳。
- 順序：一起專注 → 孵蛋 → 正計時或倒數 → 讀書房間 → 收集 17 隻 → 統計 → 分享 → Widgets。

## 重新產生

在專案根目錄執行：

```sh
swift previews/app-store/source/render.swift
```

- `source/render.swift` 是排版原稿。放角色的位置都會用全部角色檢查：放不下、互相重疊、超出畫面、壓到標題，或文字太寬，就會停下來列出問題。
- `source/sprites.json` 是角色點陣，由 `SpriteSnapshotsTests` 從 app 的角色產生，不要手改；改了角色就跑 `scripts/sprite-snapshots`。
- 其他 PNG 是 app 截圖。

## 重新拍 app 截圖

Debug build 用 `-screenshotDemo` 啟動會進入示範模式（`Den/ScreenshotDemo.swift`）：記憶體資料庫、不連 iCloud，有 70 天的示範紀錄、六個標籤、6 位朋友（沒有邀請，分頁上不會有紅色數字）、8 人的示範房間「Finals Week」，正計時，不會跳通知、評分視窗或紅點。正式版不含這段程式。再加 `-characterID <id>` 指定主角，每張的主角要輪流換，便便、兔子和 Pingu 一定要出現。

1. 建一台沒登入 Apple 帳號的 iPhone Pro 模擬器（螢幕 1206 × 2622），淺色模式、英文、12 小時制，狀態列固定 9:41：
   `xcrun simctl spawn <UDID> defaults write -g AppleLocale en_US`、`xcrun simctl spawn <UDID> defaults write -g AppleICUForce12HourTime -bool true`，重開模擬器後
   `xcrun simctl ui <UDID> appearance light`、`xcrun simctl status_bar <UDID> override --time 9:41 --batteryState charged --batteryLevel 100`
2. 安裝 Debug build，`xcrun simctl launch <UDID> dev.noky.den -screenshotDemo -characterID <id>`，用 `xcrun simctl io <UDID> screenshot` 截圖（不含動態島，`render.swift` 會自己畫）。
3. 依序截，存進 `source/`：

| 檔名 | 主角 | 畫面 |
| --- | --- | --- |
| `focus` | `pingu` | Focus 首頁 |
| `focusing` | `poopy` | 按 Start 約 20 秒後 |
| `room-focus` | `raymii` | 專注中在計時數字處往左滑（房間裡兔子、Pingu、便便同框） |
| `friends` | 任一 | Friends 分頁 |
| `statistics` | 任一 | Statistics 分頁 → Week |
| `statistics-tags` | 任一 | Statistics 分頁 → Month，往下捲到 Tags 圓餅圖 |
| `share` | `pingu` | Statistics 右上角的分享 |
| `hatch` | 任一 | Settings → Preview → Hatch（固定是兔子） |

4. 執行上面的指令。
