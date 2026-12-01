# App Store 截圖

- `overview.png`：九張宣傳圖的總覽，僅供檢查。
- `screenshots/`：正式尺寸 PNG，依檔名前綴 01–09 上傳至 App Store Connect 的 **App Screenshots** 欄位。
- 每張 **1206 × 2622 px、RGB、不含 alpha**，符合 iPhone 6.1" / 6.3" 截圖尺寸。這組是靜態截圖，不是影片 App Preview。
- 順序：選蛋 → 孵化 → 一起專注 → 讀書房間 → 專注時滑到房間 → 朋友 → 收集 17 隻 → 統計熱力圖 → Widgets。
- 角色取自目前的 `Den/Pet/PetSprites.swift` 與 `Den/Pet/NewCharacters.swift`（11 隻新角色與新蛋來自 Figma 設計稿）。

## 修改與重新產生

`source/render.swift` 是排版原稿；`source/sprites.json` 是角色點陣的快照，其他 PNG 是 App 截圖。在專案根目錄執行：

```sh
swift previews/app-store/source/render.swift
```

僅上傳 `screenshots/` 中九張 PNG；不要上傳總覽或原稿。

## 重新拍 App 截圖

Debug build 用 `-screenshotDemo` 啟動會進入示範模式（`Den/Core/ScreenshotDemo.swift`）：記憶體資料庫、不連 iCloud，有 70 天的示範紀錄、六個標籤、6 位朋友加 1 個邀請、8 人的示範房間「Finals Week」，正計時，不會跳通知或評分視窗。正式版不含這段程式。

1. 建一台沒登入 Apple 帳號的模擬器，設成深色模式，狀態列固定 9:41：
   `xcrun simctl ui <UDID> appearance dark`、`xcrun simctl status_bar <UDID> override --time 9:41 --batteryState charged --batteryLevel 100`
2. 安裝 Debug build，`xcrun simctl launch <UDID> dev.noky.den -screenshotDemo`。
3. 依序截：Focus 首頁（`01-focus`）、按 Start 後（`02-focusing`）、在計時數字處往左滑（`05-room-focus`）、Settings → Preview → Session Done（`03-celebration`）、Rooms → Finals Week（`04-room`）、Friends（`06-friends`）、Statistics → Week（`07-stats-week`）。
4. 存進 `source/`，執行上面的指令。
