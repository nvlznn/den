# Apple 服務設定

先完成「一個內購商品」，再完成「CloudKit」。不需要建立六個商品。

## 1. New Egg 內購

### 先在手機測試（不扣款）

1. Xcode 選 **Den StoreKit** scheme、你的 iPhone，按 **⌘R** 更新；不要刪 App。
2. Edit Scheme → Run → Options → StoreKit Configuration 確認是 `Den.storekit`。
3. Characters → Add New Egg → 選白／黑。只有第一顆免費，其他顯示 Apple 回傳的價格；朋友數到 2、5、15、20（之後每 +5）或等級到 1、5、15、30、50（之後每 +25）各送一顆，在下面的 Free Eggs 領。
4. 購買一次白蛋、一次黑蛋，確認同一商品可重複購買，每次只加一顆、蛋色正確。
5. 取消一次購買，確認沒有新增蛋。關閉重開，確認角色、蛋和專注時數都保留。

### 開通付款合約

1. 登入 [App Store Connect](https://appstoreconnect.apple.com/) → **Business** → **Agreements**。
2. Account Holder 在 Paid Apps 那一列選 **View and Agree to Terms**，閱讀並接受條款。
3. 完成 Banking 和 Tax Forms，確認 Paid Apps Agreement 為 **Active**，才測正式 Sandbox 商品。

### 只建立這一個商品

Apps → Den → Monetization → In-App Purchases → ＋，填入：

| 欄位 | 填入 |
| --- | --- |
| Type | **Consumable** |
| Reference Name | New Egg |
| Product ID | **dev.noky.den.egg** |

Product ID 要完全一致。顏色是在 App 內選，不需要兩個顏色商品；新增更多角色也不用新增商品。

進入商品頁後：

1. **App Store Localization** → ＋ → English (U.S.)。
2. Display Name：`New Egg`。
3. Description：`Hatch a new friend through focus!`。
4. **Price Schedule** → Add Pricing → Base Country or Region：Taiwan → Price：**NT$90**。美國售價設為 **US$2.99**；檢查日期及其他地區價格，確認儲存。
5. **Availability**：至少勾選 Taiwan；若要全球販售，選你要提供的其他地區。
6. **Review Information**：上傳 New Egg 購買視窗截圖。
7. Review Notes 可貼：

   `The first egg is free. Users also earn free eggs by reaching milestones: 2, 5, 15 and 20 mutual friends added in the app's Friends tab, then every 5 more (no invites, contacts or App Store links involved), and levels 1, 5, 15, 30 and 50, then every 25 levels. Each purchase grants one permanent egg. Users choose white or black before buying the same consumable product. Each egg reserves a unique character of that color and reveals it at level 1 after 5 hours of actual focus. Unhatched eggs count toward collection capacity. Purchases are disabled once the chosen color or the entire collection is full. Buying is always available once the first egg is chosen, whatever the milestones.`

8. 若顯示 Missing Metadata，完成商品頁剩餘必填欄位。商品資料變更最多可能需要一小時才反映在 Sandbox。
9. Xcode 改回一般 **Den** scheme（StoreKit Configuration 為 None），使用 Sandbox 測試帳號或 TestFlight 測商品載入、價格、連買、取消。
10. 第一次送審：App 新版本頁 → **In-App Purchases and Subscriptions** → 加入 New Egg，和新版 App 一起送審。

如果尚未建立正式商品，一般 Den scheme 顯示 Unavailable 是正常的；Den StoreKit 使用本機測試商品，不代表商品已上架。

### 保存與恢復

- 免費兩顆及角色進度仍存於私人 iCloud CharacterLibrary。
- 每次付款前保存 EggPurchase 意圖：顏色、保留角色、UUID。Apple 交易回傳相同 UUID。
- 驗證成功後保存交易編號和蛋，再呼叫 finish；同一交易重送不會多加蛋。
- 中斷後從 Transaction.unfinished 重試。未載入對應私人資料時，交易保持未完成。
- 已完成的消耗型購買以私人 iCloud 收據及角色資料恢復，不提供會誤導使用者的 Restore Purchases 按鈕。
- 沒有 iCloud 時只保存在裝置；刪除 App 前需讓私人 iCloud 完成同步，才能在重裝後恢复資料。
- 舊版測試中的六個非消耗型購買保留相容讀取；新版只販售 New Egg，原本取得的蛋與進度不清除。

來源：[付款合約](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements)、[建立內購](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-consumable-or-non-consumable-in-app-purchases/)、[設定內購價格](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/set-a-price-for-an-in-app-purchase/)、[完成交易](https://developer.apple.com/documentation/storekit/transaction/finish())。

## 2. CloudKit：角色、購買紀錄與全體時數

### 產生私人資料結構

1. 手機登入 iCloud，以一般 Den scheme 安裝新版並完成一段專注。
2. 登入 [CloudKit Console](https://icloud.developer.apple.com/) → 選團隊 → CloudKit Database → **iCloud.dev.noky.den** → **Development**。
3. Schema → Record Types：確認原有 CD_FocusSession、CD_FocusTag，以及新增 CD_CharacterLibrary、CD_FocusContribution、**CD_EggPurchase** 等私人 SwiftData 類型存在。購買紀錄是私人資料，不要開放 World Read。

### 建立公開時數類型

Schema → Record Types → ＋：

| 欄位 | 填入 |
| --- | --- |
| Record Type Name | **FocusContribution**（沒有 CD_ 前綴） |
| 新增 Field Name | **seconds** |
| Field Type | **Double** |

儲存後：

1. Schema → **Indexes** → ＋。
2. Record Type：FocusContribution。
3. Index Name：`FocusContribution_recordName_query`。
4. Type：**QUERYABLE**。
5. Field：**recordName** → Add。recordName 是系統 metadata，不要自行建立同名欄位。
6. Schema → **Security Roles**，設定 FocusContribution：

| Role | Read | Create | Write |
| --- | --- | --- | --- |
| World | ✓ | — | — |
| Authenticated | — | ✓ | — |
| Creator | — | — | ✓ |

World Read 也包含登入者；只有 Creator 可修改自己建立的紀錄。不要給所有 Authenticated 使用者 Write。

### 驗證與部署

1. 手機完成一段實際專注，離開 Settings 等同步，再回到 Settings；Global Focus 應有數字。手動補登不增加全體時數。
2. Console → Data → Records → Database 選 **Public** → Zone：Default → Record Type：FocusContribution → Query Records。應看到含 seconds 的貢獻。
3. 用另一個 iCloud 帳號也完成專注，確認兩台總數一致。
4. **Deploy Schema Changes to Production**，檢查私人 CD_EggPurchase 等新模型與公開 FocusContribution 的欄位、索引、權限，再部署。保留原有類型。
5. 切到 Production，確認 schema 已存在。這只搬資料結構，不會複製 Development 的測試資料。
6. 上傳 TestFlight，驗證購買資料保留與全體總数；TestFlight 使用 Production。

計算僅含實際專注，排除手動補登；離線先保存在私人 outbox，回到 App 後重試。公開資料只有原始時長及不透明識別碼，沒有標籤、角色或私人紀錄內容。CloudKit 仍有系統 metadata。

`community-schema.ckdb` 是公開類型參考片段。不要拿片段覆蓋容器完整 schema。

來源：[CloudKit 索引](https://developer.apple.com/documentation/cloudkit/inspecting-and-editing-an-icloud-container-s-schema)、[CloudKit 權限及部署](https://developer.apple.com/icloud/cloudkit/designing/)。

## 3. CloudKit：朋友系統

朋友系統全部放在公開資料庫：`Profile`、`Handle`、`FriendEdge`、`Report`。欄位與權限見 `docs/community-schema.ckdb`。

### 建立類型（Development）

1. 手機登入 iCloud，以一般 Den scheme 安裝，打開 **Friends** 分頁建立檔案、加一次好友、檢舉一次，CloudKit 會在 Development 自動建出四個類型和欄位。
2. 到 [CloudKit Console](https://icloud.developer.apple.com/) → **iCloud.dev.noky.den** → **Development** → Schema → Indexes，加上：
   - `FriendEdge`：`from` **QUERYABLE**、`to` **QUERYABLE**。沒有這兩個，朋友列表和邀請會一直是空的。
   - 四個類型都加 `recordName` **QUERYABLE**（Console 刪資料時要用）。
3. Schema → Security Roles：
   - `Profile`、`Handle`、`FriendEdge`：World 可讀、Authenticated 可建立、Creator 可寫。
   - `Report`：Authenticated 可建立、Creator 可寫，**不要**開 World 讀取。
4. 第二個 Apple ID 的裝置測完整流程（見測試清單）。

### 部署到 Production

送審前：Schema → **Deploy Schema Changes…** → 確認四個類型與 index 都在 → Deploy。沒部署的話，正式版會一直顯示「無法載入」。

### 處理檢舉（每週看一次）

1. Console → **Production** → Records → Public Database → 類型選 `Report` → Query。
2. 每筆有 `reporter`、`target`（被檢舉的人的檔案 ID）、`reason`。
3. 要看對方是誰：類型選 `Profile`，用 `profileID` = `target` 查，看 `handle`、`displayName`。
4. 違規時：
   - 刪掉查到的 `Profile`。
   - 刪掉 `Handle` 裡 recordName = `h_` 加他的 handle 的那筆。
   - 他的朋友列表裡會自動消失。
5. 處理完把那筆 `Report` 刪掉。

## 4. CloudKit：讀書房間

新增 `RoomConfig`、`RoomMember`、`RoomInvite` 三種公開記錄，`Profile` 多了 `monthSeconds`、`monthEnds`、`focusStart`、`pausedAt`。

1. 手機建一個房間、讓另一個帳號掃 QR code 加入、再邀請一次朋友，CloudKit 會在 Development 自動建出類型。
2. Indexes 加上 **QUERYABLE**（沒加的話房間列表會是空的）：
   - `RoomConfig.roomID`
   - `RoomMember.roomID`、`RoomMember.profileID`
   - `RoomInvite.to`
3. Security Roles：三種都是 World 可讀、Authenticated 可建立、Creator 可寫。
4. 送審前一樣要 Deploy Schema Changes 到 Production。


## 5. CloudKit：社交通知

別人寫入「`notifyTo` 是我」的紀錄時，iCloud 直接推播（`Den/Social/CloudKitPushSubscriptions.swift`）。四種紀錄多了這些欄位：

| 類型 | 新欄位（沒寫型別的是 STRING） |
|---|---|
| `FriendEdge` | `notifyTo`、`senderHandle`、`accepts`（INT64：1 是接受邀請，0 是新邀請） |
| `RoomInvite` | `notifyTo`、`senderHandle`、`roomName` |
| `RoomMember` | `notifyTo`、`senderHandle`、`roomName` |
| `RoomConfig` | `notifyTo` |

1. [CloudKit Console](https://icloud.developer.apple.com/) → **iCloud.dev.noky.den** → **Development** → Schema → Record Types，照上表在四個類型各加欄位（也可以用 Xcode 裝 Den 到手機，加一次好友、建房間邀請朋友、轉讓一次房主，會自動建出來）。
2. Indexes：四個類型的 `notifyTo` 都加 **QUERYABLE**，`FriendEdge.accepts`（分開邀請和接受）、`RoomInvite.from`（排除被封鎖的人；`FriendEdge.from`、`RoomMember.profileID` 本來就有）也加 **QUERYABLE**。沒加的話訂閱存不進去，收不到通知。
3. 送審前 **Deploy Schema Changes** 到 Production，確認四個 `notifyTo`、`FriendEdge.accepts`、`RoomInvite.from` 和 index 都在。
4. 不用另外設定推播憑證：iCloud 推播用 App 已有的 Push Notifications（`aps-environment`）。

## 6. CloudKit：紀錄名稱密語（17.0）

17.0 起，自己建的個人檔案、好友邀請、房間設定（第 2 版以後）、成員、房間邀請、社群時數，名稱都用私人資料庫裡的密語算（`Den/Social/PrivateNames.swift`），別人沒辦法先搶走名稱。別人的紀錄一律用查詢找。房間第 1 版用房間 ID 取名（`房間ID_v1`）。16.0 的個人檔案在使用者第一次開 17.0 時搬到新名稱。

1. 手機裝 Den（Development），打開 Friends 分頁，CloudKit 會在**私人資料庫**自動建出 `NameSecret`（欄位 `value` STRING）。
2. Security Roles：`NameSecret` **不要**開 World 讀取（只放在私人資料庫）。
3. `Profile` 新增欄位 `profileID`（STRING），Indexes 加 **QUERYABLE**。沒加的話朋友、房間成員的檔案都讀不到。其他查詢用的 index（`FriendEdge.from`/`to`、`RoomConfig.roomID`、`RoomMember.roomID`/`profileID`、`RoomInvite.to`）在第 3–5 節已經加過。
4. 送審前 **Deploy Schema Changes** 到 Production，確認 `NameSecret`、`Profile.profileID` 和它的 index 都在。

## 7. 強制更新

舊版跟新版不相容時（例如 iCloud 紀錄改格式），把 `website/min-version.json` 的 `minimum` 改成新版本號，合併進 `main` 讓網站重新部署。比這個版本舊的 app 打開或切回來時，整個 app 會換成「請更新」（開著的視窗也一起收掉），只能按按鈕去 App Store。連不上網站時照上次查到的結果。只有 17.0 以後的版本會看這個檔案。
