# 疑難排解

問題依出現的位置分組：更新提示、Feed、裝置、組建、發佈，以及 App Store Audit。請從與你所見情況相符的小節開始。關於導入前的疑問、私有網路與公開網際網路架設的取捨，以及測試人員上手時的常見問題，請參閱[常見問題](faq.md)。

有一項工具在各種情況下都派得上用場：**開發版更新**畫面。設定中的 `IOSparkleDebugSection` 會顯示已安裝的組建、Channel 的 Feed、某項操作被停用的確切原因，以及**立即檢查**和**重設已略過的更新**兩個按鈕。

## 更新提示從未出現

大多數時候，這正是更新器在盡它的本分。下表每一列都是一種刻意的抑制。

| 情況 | 你看到的現象 | 該怎麼做 |
| --- | --- | --- |
| 在 Xcode 中以 `Debug` 執行 | 沒有自動提示。 | 開啟**開發版更新**並點一下**立即檢查**（它會取得並提供更新），或設定 `allowsAutomaticChecksInDebugBuilds: true`。 |
| iOS 模擬器 | 沒有提示。操作列被停用，並顯示*模擬器不支援無線安裝。* | 在實體裝置上安裝。Feed 仍會顯示，可用來檢查版面配置與中繼資料。 |
| 裝置系統低於 `minimumOSVersion` | 沒有提示。該列被停用，並顯示*需要 iOS 17.0 或更新版本*。 | 更新裝置系統，或發佈一個 Feed 中 `minimumOSVersion` 較低的組建。 |
| 使用者點了**稍後** | 該組建在之後任何一次啟動時都不會再被提供。這項紀錄依 Channel 與 bundle identifier 分別保存，而且更新後仍會保留。 | **開發版更新 ▸ 重設已略過的更新**，或發佈一個較新的組建：略過只對單一組建有效。 |
| 仍在節流間隔內 | 距上次自動檢查不到 30 秒就回到 App，不會再發起新的檢查。 | 點一下**立即檢查**（它永遠不受節流限制），或稍候片刻。 |
| 畫面上已有另一個強制回應畫面 | 本次檢查會略過提示，等到節流間隔過後的下一次場景啟用再嘗試，同時 `state` 仍維持*有可用更新*。 | 已有其他提示視窗或表單顯示時屬於預期行為。如果檢查完成時 App 經常正處於某個流程中途，請以 `isBusy` 宣告這一點，並在更合適的時機從你自己的 UI 呈現。 |
| 在 XCTest 或 UI 測試（`XCUIApplication`）下執行 | 不進行網路檢查，也沒有提示。 | 符合預期。請用 `IOSparkleUpdater.preview(state:)` 測試你的 UI。 |
| `isBusy` 傳回了 `true` | 沒有提示。 | 符合預期；發現更新的那次檢查仍然更新了 `state`。 |

如果以上各列都不適用，就表示 Feed 本身被忽略了。更新器對此從不顯示錯誤，因此請直接檢查 Feed。

## Feed 被忽略或無法使用

**開發版更新顯示*暫時無法使用*。** 上一次檢查失敗了。在同一個網路上用瀏覽器開啟 `<channel URL>feed.json`，然後：

| 你看到的內容 | 原因 | 修正方式 |
| --- | --- | --- |
| 登入頁面、`401` 或 `403` | 該 Channel 是私有的。 | 以你的存取閘道所要求的認證資訊設定 `feedHeaders`，例如 `["Authorization": "Bearer <token>"]`。 |
| 重新導向 | Host App 只會跟隨 `https` 重新導向，而 `iosparkle` 工具完全不跟隨重新導向。 | 將 `channelURL` 指向最終的 `https` 位址。 |
| 錯誤頁面或 `404` | `channelURL` 有誤，或尚未發佈任何內容。 | `iosparkle verify --channel-url <url>` 會告訴你是哪一個步驟失敗。 |
| 有效的 JSON，但 `bundleId` 不同 | 該 Feed 是為另一個 App 或變體發佈的。 | Host App 會忽略 `bundleId` 與自身不符的 Feed。請發佈正確的 IPA，或修正 Channel URL。對於 `.dev` App，Feed 的 `bundleId` 必須是 `com.example.myapp.dev`。 |
| `"schemaVersion"` 大於 `1` | 該 Feed 是由較新版本的發佈工具寫入的。 | 更新 iOSparkle。 |
| `"schemaVersion": 1.0`、`"build": 118.0` 或某個欄位為 `null` | 整數必須是整數字面值，選用欄位必須省略，而不是設為 `null`。 | 重新產生 Feed。`iosparkle verify` 會指出有問題的欄位。 |
| URL 以 `http://` 開頭 | Channel URL 必須是 `https`。 | 使用 `https`。否則更新器完全不會發出任何請求。 |

**開發版更新顯示*尚未載入頻道更新清單。*** 點一下**立即檢查**即可執行首次檢查。

**發佈後 Feed 仍是舊的。** 裝置與來源伺服器之間的某層快取仍在提供舊的 `feed.json` 或 `manifest.plist`。這兩個檔案都必須搭配 `Cache-Control: no-store` 傳送。Host App 會要求不經快取的抓取，但 CDN 不一定會遵守。

**「開啟頻道頁面」回報*無法開啟頻道頁面。*** Safari 拒絕了該 URL，或 Channel URL 不是 `https`。

## 裝置無法安裝

關於本節的每一項，首先要知道：Host App 把安裝 URL 交給 iOS 之後，下載是由系統安裝程式執行，而不是由 App 執行。安裝程式會顯示它自己的錯誤，而且從不回報給 App。

### 無法覆蓋安裝 App Store 版本

**症狀。** 裝置上已經裝有 App Store 或 TestFlight 版本，安裝 OTA 組建時失敗並顯示*無法安裝*之類的訊息，或必須先刪除 App Store 版 App、失去其資料後才能安裝。

**原因。** 兩個組建使用相同的 bundle identifier。只有當現有 App 本身是透過佈建描述檔安裝的，iOS 才會以 OTA 安裝檔覆蓋安裝它。App Store 組建並不是這樣安裝的。

**修正方式。** 讓接收 OTA 更新的 App 使用以 `.dev` 結尾的專屬識別碼，並發佈與之相符的 Channel。

- Dual-Target：將 `MyAppDev` 的 `PRODUCT_BUNDLE_IDENTIFIER` 設為 `com.example.myapp.dev`。
- Single-Target：將 `PRODUCT_BUNDLE_IDENTIFIER[config=Debug]` 與 `PRODUCT_BUNDLE_IDENTIFIER[config=DevOTA]` 設為 `com.example.myapp.dev`。
- IPA 的 `CFBundleIdentifier`、Feed 的 `bundleId` 以及 manifest 的 `bundle-identifier` 都必須是 `com.example.myapp.dev`。`iosparkle publish` 會從 IPA 推導出這三者，因此只要以正確的設定封存正確的目標就夠了。

如此一來，兩個 App 就能在裝置上並存，每次 OTA 更新都會就地取代上一個 OTA 組建。

### 「未受信任的開發者」，或安裝後 App 無法啟動

以開發用途簽署的組建，在裝置明確表示信任之前都不會受信任。

- 第一次嘗試啟動之後，開啟**設定 › 一般 › VPN 與裝置管理**，選擇你的開發者憑證，然後點一下**信任**。
- 在 iOS 16 及更新版本上，以開發用途簽署的 App 還需要開啟**開發者模式**：**設定 › 隱私權與安全性 › 開發者模式**，然後將裝置重新開機。第一次從 Xcode 執行到該裝置時，Xcode 會提示你開啟它；以無線方式安裝的組建無法替你完成這一步。
- Ad Hoc 佈建描述檔同樣需要開發者模式。

### 裝置不在佈建描述檔中

**症狀。** 下載完成後安裝失敗。

**原因。** 無線安裝只適用於有授權裝置的佈建描述檔：Development 與 Ad Hoc 佈建描述檔會列出裝置識別碼；In-House 佈建描述檔則涵蓋所有裝置。

**修正方式。** 在你的開發者帳號中註冊該裝置的識別碼，重新產生佈建描述檔，再重新封存並發佈。該識別碼就是 Xcode **Devices and Simulators** 視窗中該裝置的 *Identifier* 欄位。同時確認佈建描述檔沒有過期：Development 與 Ad Hoc 佈建描述檔會在 12 個月後過期。

### 點一下「安裝」後沒有開始下載

**症狀。** 系統對話框出現且使用者已確認，但安裝以錯誤收場，或一直停在*等待中*。

安裝程式無法取得 manifest 或安裝檔。它在獨立的行程中執行，不會附帶 Host App 的任何請求標頭或 cookie，也不會沿用 App 的任何憑證例外，所以請用一個不額外傳送任何東西的用戶端檢查這兩個 URL：

```sh
curl -sS -o /dev/null -w '%{http_code} %{content_type}\n' https://ota.example.com/my-app-dev/manifest.plist
curl -sS -o /dev/null -r 0-0 -w '%{http_code} %{content_type}\n' https://ota.example.com/my-app-dev/app-118.ipa
```

| `curl` 顯示 | 原因 | 修正方式 |
| --- | --- | --- |
| `401` 或 `403` | 來源伺服器要求安裝程式無法提供的驗證：Basic 驗證、工作階段 cookie、必要的請求標頭。 | 以免驗證的方式提供 manifest 與安裝檔，或使用經過簽署的短效 URL（[自架與私有 Channel](self-hosting.md)）。 |
| `200` 且為 `text/html` | 回傳的是登入頁面或錯誤頁面而不是 manifest，或 manifest 的類型標示錯誤。 | 檢查回應內容。以 `text/xml` 提供 `manifest.plist`，且不加驗證。 |
| manifest 回傳 `302` 或 `307` | 發生了重新導向。某些 iOS 版本無法正確處理重新導向至帶有簽署查詢字串的 manifest URL。 | 直接以 `200` 提供 manifest。 |
| `200` 但沒有 `Content-Length`，或帶有 `Transfer-Encoding: chunked` | 安裝檔遭到轉換。 | 以 `application/octet-stream` 提供安裝檔，附上精確長度，且不做動態壓縮。 |
| 憑證錯誤 | 裝置不信任該憑證。 | 請見下一節。 |
| 裝置位於私有網路或 VPN 中 | 安裝程式使用系統的 DNS 解析程式與系統路由。 | 確認從裝置本身就能連到該主機。 |

同樣的 `curl` 指令加上 `-H "Authorization: Bearer …"` 後，對 `feed.json` 應該仍然可用。那是 Host App 發出的唯一請求，也是唯一能帶標頭的請求。

### TLS：私有 CA、App Transport Security、Tailscale

**症狀。** 從 Mac 可以連到 manifest，但裝置始終停在*等待中*，或裝置上的 Safari 跳出憑證警告。

安裝程式以系統信任儲存區套用 App Transport Security，不採用 Host App 的任何例外設定。App 的 `Info.plist` 中的 `NSAllowsArbitraryLoads` 或 `NSExceptionDomains` 項目對它毫無作用。

- **自行簽署的憑證或私有 CA。** 憑證鏈必須終止於裝置信任的 CA。私有根憑證只有在每台裝置上都已安裝，*而且*在**設定 › 一般 › 關於本機 › 憑證信任設定**中啟用完全信任時才有效。建議優先使用公開 CA 簽發的憑證。對於只能透過通道連線的主機，這代表要使用 ACME **DNS-01** 憑證，它透過 DNS 記錄證明網域擁有權，不需要開放任何連接埠。
- **Tailscale。** iPhone 必須已連上 Tailscale App，且該 tailnet 必須啟用 MagicDNS 與 HTTPS。在裝置上測試：用 Safari 開啟 `https://<machine>.<tailnet>.ts.net/my-app-dev/feed.json`。如果 Safari 連得上，安裝程式也連得上。
- **舊版 TLS。** 必須使用 TLS 1.2 或更新版本，並支援前向保密。

檢查主機所出示的憑證：

```sh
openssl s_client -connect ota.example.com:443 -servername ota.example.com </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -dates
```

### `127.0.0.1` 永遠行不通

安裝程式拒絕從裝置本身抓取內容。放在你 Mac 上的 Channel 必須讓裝置能以名稱連線。

### App 結束後就沒有下文

**症狀。** 使用者點了**更新**，App 立刻關閉，但更新沒有安裝，或隔了很久才安裝。

App 立刻關閉是正確的：系統接受安裝請求後，更新器會儲存場景回復狀態，執行選用的結束前 hook（最長 `exitHookTimeout`，預設 2 秒），然後結束，讓安裝程式取代 App。進度會顯示在主畫面的圖示上。如果圖示一直停在*等待中*或回報錯誤，表示安裝程式無法取得 manifest 或安裝檔；請見[點一下「安裝」後沒有開始下載](#點一下安裝後沒有開始下載)。

永遠不會完成的 hook 會被逾時截斷，因此它無法拖住安裝。如果你需要超過兩秒，請刻意調高 `exitHookTimeout`。

## 組建失敗

| 診斷訊息 | 原因 | 修正方式 |
| --- | --- | --- |
| `main actor-isolated default value in a nonisolated context` | `IOSparkleUpdater` 被建立為某個非 `@MainActor` 型別的儲存屬性預設值，或被建立為全域 `let`。 | 在 `@MainActor` 型別中建立它：SwiftUI 的 `App` 或 `View`、`UIResponder` 子類別，或你標記為 `@MainActor` 的型別。 |
| 組建上架目標時出現與 `...IOSparkle...` 相關的 `Undefined symbols` | 某個原始碼檔案以 `#if canImport(iOSparkle)` 做條件編譯，而開發變體組建到同一個 products 目錄之後，這個條件就會變成 `true`。 | 改用 `#if IOSPARKLE_ENABLED`（或專案自己的開發旗標）做條件編譯，並確保上架設定中沒有設定它。 |
| `default argument cannot be both main actor-isolated and @concurrent` | 一個在主 actor 之外 await 的 `beforeExitForInstall` 閉包被直接寫在 `IOSparkleUpdater(…)` 呼叫之中。 | 在獨立的陳述式中宣告 `Configuration` 再傳入：請見[撰寫結束前的 hook](client-sdk.md#撰寫結束前的-hook)。 |
| `Unable to resolve module dependency: 'iOSparkle'` | 專案參照了該套件，但沒有連結到目標中。 | 目標需要同時具備三項：套件參照、其 *Frameworks, Libraries, and Embedded Content* 中的 `iOSparkle` 產品，以及其 *Link Binary With Libraries* 階段中的 `iOSparkle` 項目（即 `project.pbxproj` 中的 "iOSparkle in Frameworks"）。 |

## 發佈問題

以下每則訊息都由 `iosparkle` 工具輸出至標準錯誤。

| 訊息 | 原因 | 修正方式 |
| --- | --- | --- |
| `feed.json returned HTTP 404`（來自 `verify`） | 該 Channel URL 下沒有發佈任何內容。 | 先發佈，或修正 URL 的路徑。 |
| `feed.json returned HTTP 401` 或 `403` | 該 Channel 是私有的。 | 加上 `--header "Authorization: Bearer <token>"`。 |
| `feed.json returned HTTP 302`（或其他 `3xx`） | 該 URL 會重新導向，通常是從 `http` 轉到 `https`，或轉到登入頁面。此工具不跟隨任何重新導向。 | 使用最終的 `https` URL。 |
| `Could not fetch feed.json: …` | 網路、DNS、TLS 或逾時問題。 | 檢查主機；如果只是速度慢，就調高 `--timeout`。 |
| `--channel-url must be an absolute HTTPS URL.` | `publish` 需要 `https`；該 URL 含有認證資訊或沒有主機。 | 修正 URL。 |
| `IPA build 119 must be greater than Channel build 119. Use --force to override.` | 這個組建已經發佈過了。 | 從 `iosparkle next-build` 取得下一個編號。 |
| `Channel bundleId '…' differs from IPA bundleId '…'. Use --force to override.` | 該 IPA 屬於另一個 App 或變體。 | 封存正確的目標。 |
| `IPA SHA-256 mismatch with feed.json.` | `app-<build>.ipa` 底下提供的是另一個檔案，或快取提供的是舊檔案。 | 安裝檔名稱一經使用就不可變更：以新的組建編號重新發佈，並清除快取。 |
| `IPA size mismatch. feed.json specifies … bytes, Content-Length is …` | 同上，或來源伺服器轉換了安裝檔。 | 同上。 |
| `IPA response requires a positive Content-Length.` | 來源伺服器沒有傳送長度。 | 將安裝檔以靜態 `application/octet-stream` 提供。 |
| `manifest.plist bundle-identifier does not match feed.json bundleId '…'` | manifest 與 Feed 被分開編輯過。 | 以 `publish` 重新產生兩者。 |
| `manifest.plist requires a software-package asset with an absolute HTTPS IPA URL.` | manifest 中的安裝檔 URL 不是 `https`。 | 傳一個 `https` URL 給 `--ipa-url`。 |
| `An App Store Distribution profile cannot be installed over itms-services://…` | 該 IPA 是為 App Store 匯出的。 | 改用 `development` 或 `release-testing` 方式匯出。 |
| `OTA installation requires a signed iOS build with embedded.mobileprovision.` | 該 IPA 未經簽署。 | 匯出已簽署的組建。 |
| `CFBundleVersion must be a positive integer.` | 封存檔的組建編號為空或不是數字。 | 設定 `CURRENT_PROJECT_VERSION`，通常取自 `iosparkle next-build`。 |
| `Existing feed.json is invalid: …. Use --force to replace it.` | Channel 中已有一個不是有效 v1 文件的 Feed。 | 如果確實有意如此，請使用 `--force`。 |
| `Could not lock Channel directory '…'` | 另一次發佈正在進行，或某次發佈中途中斷，在 Channel 旁留下了 `.iosparkle-lock-<name>`。 | 等待；或在確認沒有發佈正在進行後，移除殘留的鎖定目錄。 |
| `--ssh requires [user@]host:/remote/dir …` | `--ssh` 目標不是絕對目錄路徑，或含有 `..`。 | 使用 `user@host:/absolute/path`。 |
| `SSH Channel operation failed …` | `ssh` 無法完成驗證；它以批次模式執行，從不提示輸入。 | 設定金鑰驗證。以 `ssh -o BatchMode=yes user@host true` 測試。 |

## App Store Audit 發現的問題

每項發現都會指出產出檔案內部的路徑。它們的意思都一樣：iOSparkle 的程式碼或中繼資料進入了上架組建。

| 發現 | 意義 | 修正方式 |
| --- | --- | --- |
| `Bundle entry name contains iOSparkle.` | 內嵌了名稱含有 iOSparkle 的框架、bundle 或檔案。 | 從上架目標的 *Frameworks* 與 *Copy Bundle Resources* 中移除該套件。 |
| `Remove itms-services from LSApplicationQueriesSchemes.` 或 `… from CFBundleURLTypes/CFBundleURLSchemes.` | 某個 App 延伸功能或 App 本身宣告了該 scheme。iOSparkle 並不需要它。 | 刪除該宣告。 |
| `Found N raw byte match(es) for iosparkle`、`itms-services` 或 `download-manifest` | 來自 iOSparkle 的字串字面值被編譯進了上架二進位檔。 | 常見原因是以 `#if canImport(iOSparkle)` 而非明確的條件做條件編譯，或在上架設定中仍定義了 `IOSPARKLE_ENABLED`。請改用 `#if IOSPARKLE_ENABLED`，且只為開發變體定義該條件，然後重新組建。 |
| `Found iOSparkle symbol '…'` | iOSparkle 被連結進了上架二進位檔；即使經過剝除，其符號仍會留在 dSYM 中。 | 從上架目標中移除該套件相依性。在 Single-Target 方案中，保留 `EXCLUDED_SOURCE_FILE_NAMES[config=Release] = iOSparkle.o`。 |
| `ProvisionedDevices is present`、`ProvisionsAllDevices is true` 或 `get-task-allow is true` | 該產出檔案是 Development、Ad Hoc 或 In-House 組建，而不是 App Store 組建。 | 以 App Store 簽署方式封存，或以 `CODE_SIGNING_ALLOWED=NO` 產生未簽署的發行版封存檔。 |
| `No dSYM bundles found.` | 該封存檔中沒有可供檢查的符號。 | 將 *Debug Information Format* 設為 *DWARF with dSYM File*，然後重新封存。 |
| `No companion dSYM bundles for this .ipa.`（建議性質） | 稽核了不含 dSYM 的單獨 `.ipa` 或 `.app`。檢查雖然通過，但實際上無法執行。 | 稽核 `.xcarchive`。 |
| `Expected exactly one .app in Applications; found 0` | 該路徑不是 App 封存檔。 | 傳入 `.xcarchive` 本身，而不是其中的某個資料夾。 |
| `Could not decode embedded.mobileprovision` | 佈建描述檔已損毀。 | 重新封存。 |

**稽核在單獨的 `.app` 上失敗，在封存檔上卻通過。** 一般組建產出的 `.app` 未經剝除，仍含有除錯路徑。如果簽出目錄的名稱含有 `iosparkle`，原始位元組檢查就會比對到這些路徑，並以 `Found N raw byte match(es) for iosparkle` 失敗。請稽核 `.xcarchive`（其二進位檔已經剝除），或像 Xcode 一樣先剝除一份複本：`xcrun strip -D MyApp.app/MyApp`。真正的殘留在剝除後依然存在；除錯路徑則不會。

**稽核在應該失敗時卻通過了。** 有兩種情況會讓稽核失去意義：

- 組建失敗了，卻仍然稽核了它不完整的 `.app`。連結步驟失敗會留下一個沒有二進位檔的 bundle，自然什麼也找不到。每次 `xcodebuild` 都必須以 `0` 結束，才能稽核其產出檔案；而且必須先刪除過時的封存檔。
- 稽核的封存檔不對。以正向對照組來確認：`iosparkle audit-appstore build/MyAppDev.xcarchive` 必須以非零狀態結束。如果它通過了，請先查明原因，再去相信上架封存檔的通過結果。

## 尋求協助

回報問題時，請附上：**開發版更新**畫面（已安裝組建、頻道更新清單的各列，以及任何被停用的操作）、`iosparkle verify --channel-url <url>` 的輸出、涉及 App Store Audit 時 `iosparkle audit-appstore` 的輸出，以及[點一下「安裝」後沒有開始下載](#點一下安裝後沒有開始下載)中的兩行 `curl` 指令。不要放入真實的網域與權杖；請將它們替換為 `ota.example.com`。
