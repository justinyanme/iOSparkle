# 常見問題

關於簽署、裝置安裝、私有網路與 App Store 合規的解答。命令列診斷與錯誤訊息請參閱[疑難排解](troubleshooting.md)。

## 適用範圍、簽署與 App Store 合規

### iOSparkle 與 TestFlight 有何不同？我需要 Apple Developer Enterprise 帳號嗎？

標準的 99 美元 Apple Developer Program 帳號即可直接使用，只要採用 **Development** 或 **Ad Hoc**（`release-testing`）匯出。你不需要 Apple Developer Enterprise（`In-House`）帳號，組建幾秒內就能發佈到你的 **Channel**，不必排隊等候 Beta App Review。

代價在於裝置範圍：Development 與 Ad Hoc 佈建描述檔只授權一份固定的已註冊裝置 UDID 清單（受 Apple 每個產品系列每年裝置數量上限的限制）。因此，iOSparkle 非常適合內部與團隊的快速迭代，而 TestFlight 仍是大規模對外 Beta 發佈的合適工具。

### 整合 iOSparkle 會導致 App Store 審查被拒嗎？

不會，前提是要上架的目標始終不編譯 iOSparkle。採用[雙 Target 或單 Target 隔離](quickstart.md#1-選擇隔離模式)後，App Store 變體既不連結 `iOSparkle`，也不定義 `IOSPARKLE_ENABLED`，要上架的二進位檔中不會留下任何自我更新程式碼、符號或 `itms-services://` 字串。

送審前，請對每個要上架的封存檔執行 `iosparkle audit-appstore`（[CLI 與 App Store Audit](cli-and-audit.md#iosparkle-audit-appstore)）；只有在全部五項檢查都確認沒有任何殘留時，它才會以結束代碼 `0` 通過。

### 更新能在背景靜默安裝嗎？為什麼點一下「更新」後 App 會關閉？

不能。除了 MDM 管理的裝置之外，iOS 在開始無線更新之前，一律要求使用者透過系統安裝對話框確認。

你確認後，`IOSparkleUpdater` 會儲存場景還原狀態，執行 `beforeExitForInstall` 掛鉤（若有設定；受 `exitHookTimeout` 限制，預設 2 秒），然後立即終止程序，讓 iOS 能取代 App 套件，而不會與執行中的 App 發生死結（[撰寫結束前的 hook](client-sdk.md#撰寫結束前的-hook)）。下載與安裝進度會顯示在主畫面的圖示上。

## 裝置安裝

### 為什麼連結能正常開啟，有人的 iPhone 卻無法安裝組建，或安裝後無法開啟？

實體裝置上幾乎所有的安裝失敗，都來自以下四個原因：

1. **內嵌的佈建描述檔（`embedded.mobileprovision`）中缺少該裝置的 UDID。** 簽署憑證識別的是你的開發者團隊，而 `.ipa` 內的 Development 或 Ad Hoc 佈建描述檔列出的是允許安裝該套件的確切裝置。在 Apple Developer 入口網站新增裝置 UDID，**不會**回溯授權已經發佈到 Channel 上的 `.ipa` 檔案——你必須重新產生佈建描述檔，重新封存並匯出，再以新的組建執行 `iosparkle publish`。
2. **這支手機從未透過 Xcode 執行過 App（開發者模式與憑證信任）。** 在 iOS 16 及更新版本上，Development 與 Ad Hoc 組建都需要開啟 **設定 › 隱私權與安全性 › 開發者模式**（並重新開機）。透過 USB 或無線除錯連線時，Xcode 會提示開啟開發者模式，但 OTA 安裝無法替你開啟。首次安裝以開發用途簽署的組建時，還需要在 **設定 › 一般 › VPN 與裝置管理** 中信任簽署憑證。
3. **Bundle ID 與 App Store 或 TestFlight 安裝衝突。** 如果某個 App 與 OTA 套件的 Bundle ID 相同，iOS 會拒絕覆蓋安裝，除非該 App 本身也是透過佈建描述檔安裝的。為開發變體指定專用的 `.dev` 識別碼，例如 `com.example.myapp.dev`，兩個組建就能在同一台裝置上並存，OTA 更新也會就地取代開發組建，而不會刪除 App Store 版 App 或失去其資料（[為什麼要使用獨立的 `.dev` Bundle ID](quickstart.md#為什麼要使用獨立的-dev-bundle-id)）。
4. **iOS 系統安裝程式無法透過受信任的 HTTPS 取得 `manifest.plist` 或 `.ipa`。** 交接之後，會由另一個獨立的系統程序取得這兩個檔案，它不會帶上 **Host App** 的任何標頭、Cookie 或 `Info.plist` 憑證例外。請確認裝置位於 Channel 所在的網路中，並且信任其 TLS 憑證（[疑難排解](troubleshooting.md#裝置無法安裝)）。

## 私有網路與公開網際網路

### 我應該把 Channel 架設在私有網路還是公開網際網路上？

只要測試人員連得上私有網路，就應將 Channel 架設在**私有網路**上，而非公開網際網路。開發組建通常包含尚未發表的功能與符號；讓 Channel 遠離公開網際網路，可以杜絕公開曝光，同時完全不需要驗證程式碼、權杖或預先簽署 Worker——只要那四個靜態檔案即可（[第 1 層：零程式碼靜態託管](self-hosting.md#第-1-層零程式碼靜態託管)）。

有兩種零程式碼的私有網路方案能符合 iOS 嚴格的 TLS 規則：

- **覆疊網路通道：** **Tailscale Serve**（`https://<machine>.<tailnet>.ts.net/...`，自動提供 Let's Encrypt HTTPS），或 **WireGuard / Surge Ponte** 搭配你自己的網域，以及透過 ACME **DNS-01** 核發的 Let's Encrypt 憑證——只要通道保持連線，就能從任何地方存取。
- **辦公室或家用 Wi-Fi（區域網路）：** 透過本機 DNS 或分離式 DNS（split-horizon），將你自己的網域（`ota.example.com`）指向一台使用 ACME **DNS-01** Let's Encrypt 憑證的內部主機——連上該 Wi-Fi 的裝置可直接安裝，**不需要 VPN App，也不需要自訂根 CA**。

請避免使用單純的 `http://`、直接使用區域網路 IP 位址或自我簽署憑證（除非在每台測試裝置上都手動安裝了私有根 CA 並授予完全信任）：iOS 系統安裝程式會依據系統信任儲存區強制執行 App Transport Security，並忽略 `Info.plist` 中的例外設定。

只有在外部測試人員無法加入你的私有網路或 tailnet 時，才使用公開託管——[Capability URL](self-hosting.md#秘密路徑capability-url) 或[動態預先簽署服務](self-hosting.md#第-2-層動態預先簽署服務)。

### 如果我的 Channel 只能從內部網路存取，離開內網用行動網路開啟 App 時會怎樣？

什麼都不會出錯，也不會跳出錯誤提示。自動檢查使用暫時性、無快取的請求，`requestTimeout` 很短（預設 `4` 秒），並會靜默吞下網路錯誤。Host App 在離開內網時一切照常，下次在你的私有網路或通道中回到前景時，就會自動取得更新。

## 日常工作流程

### 在 Xcode 中除錯時，更新提示會干擾我嗎？

不會。`allowsAutomaticChecksInDebugBuilds` 預設為 `false`（[`Configuration`](client-sdk.md#configuration)），因此 `Debug` 執行時會略過前景自動提示。如果你想測試 **Feed**，或切換回最新發佈的 `-O` 組建，隨時可以開啟 **開發版更新** 並點一下 **立即檢查**。

### 點一下「稍後」之後，要如何讓更新提示再次出現？

點一下 **稍後** 只會針對那個特定的 `build` 編號隱藏自動提示（依 Channel 與 Bundle ID 分別記錄）。發佈較新的組建會自動再次提示；若想立即重新提示或安裝同一個組建，請開啟 **開發版更新** 並點一下 **重設已略過的更新** 或 **更新**（[更新提示從未出現](troubleshooting.md#更新提示從未出現)）。
