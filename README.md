# CCU 監控（iPhone 版）

和 YamahaMotorOn **同時使用**：顯示電瓶電壓、水溫、轉速、暖車進度等車況。暖車倒數會顯示在**鎖定畫面和動態島**（即時動態）。

功能和 Android 版相同：儀表（轉速錶、暖車可變紅線、電壓、水溫、油門、壓車角度）、車況（換機油、油耗與剩餘油量、電瓶健康、進氣與點火、故障碼）、行程紀錄、警示。手機橫放會切換成騎乘大儀表。

> ⚠️ 這個版本是在沒有 Mac 的環境寫的，**還沒有在 Xcode 編譯過**。第一次編譯如果出現紅色錯誤，把錯誤訊息截圖傳回來就能修。

## 需要什麼

- 一台 Mac，安裝 App Store 上的 **Xcode**（16 以上）
- iPhone（iOS 17 以上）和傳輸線
- 一個 Apple ID（免費的就可以）

## 安裝步驟

1. **打開專案**：解壓縮後雙擊 `CcuMonitor.xcodeproj`。
2. **登入 Apple ID**：Xcode 選單 **Xcode → Settings → Accounts**，按左下角 **+** 加入你的 Apple ID。
3. **改套件識別碼**（免費帳號一定要做，因為識別碼全世界不能重複）：
   - 左側點最上面藍色的 **CcuMonitor** 專案 → 中間選 **PROJECT** 下的 CcuMonitor → **Build Settings** 分頁 → 選 **All**。
   - 搜尋 `BUNDLE_ID_PREFIX`，把 `tw.ccumonitor.ios` 改成自己的，例如 `tw.你的名字.ccumonitor`（只能用英文、數字、點和減號）。
4. **選開發團隊**：在 **TARGETS** 底下，**CcuMonitor** 和 **WarmUpWidgetExtension** 兩個都要設定：
   **Signing & Capabilities** 分頁 → 勾選 **Automatically manage signing** → **Team** 選你的名字（Personal Team）。
5. **iPhone 開啟開發者模式**：iPhone 用線接上 Mac，到 **設定 → 隱私權與安全性 → 開發者模式** 打開，手機會重開機。
6. **安裝**：Xcode 上方的裝置選單選你的 iPhone，按 ▶︎（Run）。
7. **第一次開啟**：iPhone 會說「不受信任的開發者」：到 **設定 → 一般 → VPN 與裝置管理**，點你的 Apple ID → **信任**。

免費 Apple ID 安裝的 app **7 天後會失效**，到時接上 Mac 再按一次 ▶︎ 就好。付費開發者帳號（每年 US$99）可以用一年，也能用 TestFlight 分享給別人。

## 使用

1. 打開 YamahaMotorOn，照平常連上車。
2. 打開「CCU 監控」，允許**藍牙**和**通知**。幾秒內右上角會變成「即時連線」。
3. **暖車即時動態**：iOS 只允許 app 在畫面上時開始即時動態，所以**發動後打開 CCU 監控一下**，之後鎖螢幕或切到別的 app，鎖定畫面和動態島都會持續顯示暖車進度和倒數。
4. 暖好時手機會震動；如果 app 在背景，會再跳一則「可以正常催了」的通知。
5. 切到背景會繼續收資料；從多工畫面把 app 滑掉就會停止，行程會先存起來。

## 它怎麼做到不衝突

- 這個 app **不掃描、不自己連車**，只加入 iPhone 上 YamahaMotorOn 已經建立好的連線（iOS 會讓多個 app 共用同一條藍牙連線）。
- 放開時只取消自己的使用，連線本身留給 YamahaMotorOn。
- **完全不會送任何資料給車子**，只旁聽 YamahaMotorOn 已經在收的資料，儀表的時間和手機電量都交給 YamahaMotorOn。

## 第一次測試請回報

1. Xcode 編譯有沒有錯誤（有的話截圖）。
2. 狀態有沒有變成「即時連線」，電壓、水溫數字合不合理。
3. 「設定 → 監控」顯示的 CCU 類型是 SCCU1 還是 SCCU2。
4. 鎖定畫面和動態島有沒有出現暖車進度。
5. 這段時間 YamahaMotorOn 是否一切正常。

「設定 → 通訊紀錄」可以按「分享」把紀錄傳回來。

## 專案結構

| 資料夾 | 內容 |
|---|---|
| `CcuMonitor/Core` | 協定解析、暖車邏輯、行程紀錄、資料儲存（和 Android 版同一套規則） |
| `CcuMonitor/Services` | 藍牙（`CcuManager`）、警示、壓車角度、即時動態控制 |
| `CcuMonitor/Views` | SwiftUI 畫面 |
| `Shared` | 即時動態的資料格式（app 和小工具共用） |
| `WarmUpWidget` | 鎖定畫面／動態島的即時動態畫面 |
| `Config` | Info.plist（背景藍牙、小工具設定） |
