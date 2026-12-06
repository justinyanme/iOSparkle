# CLI 與 App Store Audit

`iosparkle` 命令列工具把發佈流程濃縮成四個指令：

| 指令 | 用途 |
| --- | --- |
| [`next-build`](#iosparkle-next-build) | 讀取 Channel，輸出下一個組建編號。 |
| [`publish`](#iosparkle-publish) | 驗證 IPA，並寫入或上傳 Channel 的四個檔案。 |
| [`verify`](#iosparkle-verify) | 端對端檢查已發佈的 Channel。 |
| [`audit-appstore`](#iosparkle-audit-appstore) | 證明 App Store 封存檔中沒有任何 iOSparkle 殘留。 |

它是位於 `cli/` 的獨立 Swift 套件，只使用 macOS 系統框架，沒有任何第三方相依套件。

## 安裝

從 [GitHub 最新 Release](https://github.com/justinyanme/iOSparkle/releases/latest) 下載經過簽署與公證的通用二進位檔（`iosparkle-macos-universal.tar.gz`）及其 `SHA256SUMS` 檔案，驗證總和檢查碼，再將 `iosparkle` 放到 `PATH` 中（需要 macOS 13 或以上版本）：

```sh
curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/iosparkle-macos-universal.tar.gz
curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/SHA256SUMS
shasum -a 256 --check SHA256SUMS
tar -xzf iosparkle-macos-universal.tar.gz
mkdir -p "$HOME/.local/bin" && mv iosparkle "$HOME/.local/bin/"
```

或者，也可以從原始碼檢出自行組建（需要 Swift 6 與 macOS 13 或以上版本）：

```sh
swift build -c release --package-path cli
alias iosparkle="$PWD/cli/.build/release/iosparkle"
```

也可以直接使用 `swift run --package-path cli iosparkle --help`，不需要另外的組建步驟。

## 慣例

- **用法**為 `iosparkle <command> [options]`。`iosparkle --help` 會列出所有指令，`iosparkle <command> --help` 會輸出該指令確切的用法說明，`iosparkle --version` 會輸出工具的版本。
- **選項**的值寫成 `--option value` 或 `--option=value`。`--header` 與 `--ssh-option` 可以重複指定；其他選項只能指定一次。`--notes` 一律將下一個參數視為字面文字，即使它以 `-` 開頭也一樣。
- **`--json`** 會在標準輸出印出機器可讀的結果。失敗時，JSON 錯誤物件會寫到標準輸出，另有一行供人閱讀的說明寫到標準錯誤。
- **結束代碼。** 成功為 `0`，用法錯誤為 `64`，其他所有失敗皆為 `1`。失敗時不會寫入任何內容到 Channel，也不會輸出任何成功訊息，因此腳本只要相信結束代碼即可。
- **失敗即關閉（fail closed）。** 無法讀取的 Channel、無效的 Feed、無法以無線方式安裝的套件：每一種都視為錯誤，絕不會退回預設值。
- **`--channel-url`** 必須是絕對 URL。`publish` 要求 `https`；`next-build` 與 `verify` 也接受 `http`，方便檢查本機測試主機。若缺少結尾斜線會自動補上。含有使用者名稱或密碼的 URL 會被拒絕。
- **`--header "Key: Value"`** 會加入一個請求標頭，可重複指定。標頭只會隨 `feed.json` 請求送出，與 Host App 能做到的事一致。
- **`--timeout <seconds>`** 是每個請求的逾時時間，預設為 `10`。
- **一律不跟隨重新導向。** `3xx` 會回報為錯誤，因此登入頁面絕不會被誤認為不存在的 Feed。

## `iosparkle next-build`

```text
Usage: iosparkle next-build --channel-url <url> [--header "Key: Value"]... [--timeout <seconds>] [--json]
```

在完全不使用快取的情況下讀取 Channel 的 `feed.json`，並輸出下一次組建應使用的組建編號。CI 工作就是藉此取得單調遞增的 `CFBundleVersion`，而不必在其他任何地方保存狀態。

| `feed.json` 回應 | 輸出 | 結束代碼 |
| --- | --- | --- |
| `200` 且 Feed 有效 | Feed 的 `build` 加一 | `0` |
| `404`——Channel 尚不存在 | `1` | `0` |
| 其他任何情況：`401`、`403`、`5xx`、重新導向、逾時、無效的 Feed，或是針對較新 schema 撰寫的 Feed | 不輸出；在標準錯誤印出一則錯誤 | 非零 |

只有直接回傳的 `404` 才算是新的 Channel。其他任何非預期的結果都會讓指令失敗，因此憑證問題或服務中斷絕不會在不知不覺中重設你的組建編號。

```sh
BUILD=$(iosparkle next-build --channel-url https://ota.example.com/my-app-dev --header "Authorization: Bearer $FEED_TOKEN")
```

使用 `--json` 時：

```json
{"channelURL":"https://ota.example.com/my-app-dev/","currentBuild":118,"nextBuild":119,"status":"ok"}
```

## `iosparkle publish`

```text
Usage: iosparkle publish --ipa <path> --channel-url <url> (--out <dir> | --ssh <[user@]host:/remote/dir>)
       [--ipa-url <url>] [--manifest-url <url>] [--commit <sha>] [--notes <text> | --notes-file <path>]
       [--keep-builds <N>] [--ssh-port <port>] [--ssh-option <opt>]... [--force] [--json]
```

接收一個以裝置佈建方式簽署的 IPA，產生完整的 Channel 目錄：`app-<build>.ipa`、`manifest.plist`、`feed.json` 與 `index.html`。

```sh
iosparkle publish --ipa build/MyAppDev.ipa --channel-url https://ota.example.com/my-app-dev \
  --out ./channel --commit "$GIT_COMMIT" --notes-file notes.txt
```

```text
Published com.example.myapp.dev 1.4.0 (118) to /path/to/channel
```

### 寫入前會檢查什麼

所有檢查都在你的 Mac 上、針對 IPA 的一份私有副本進行。目的地永遠只是存放檔案的地方。

**IPA**

- 它是一般檔案，而且是只含有一個 App 目錄 `Payload/<Name>.app` 的 ZIP 封存檔。
- `Info.plist` 中的 `CFBundleIdentifier` 與 `CFBundleShortVersionString` 不為空，`CFBundleVersion` 為正整數。
- `embedded.mobileprovision` 存在且可以解碼，而且其佈建描述檔允許無線安裝：它列出了裝置（`ProvisionedDevices`），或 `ProvisionsAllDevices` 為 true，或 `get-task-allow` 為 true。App Store 匯出的 IPA 以上皆不符合，會被拒絕並顯示：

  ```text
  An App Store Distribution profile cannot be installed over itms-services://. Sign the IPA with Development or Ad Hoc provisioning.
  ```

**現有的 Channel**（除非指定了 `--force`）

- 如果已經有 `feed.json`，它必須有效，其 `bundleId` 必須與 IPA 的相同，而且 IPA 的組建編號必須嚴格大於它的 `build`：

  ```text
  IPA build 119 must be greater than Channel build 119. Use --force to override.
  ```

  `--force` 會一次略過這三項檢查。請用它來重新發佈修正後的組建，或將 Channel 移到另一個 bundle identifier——絕不要用它來略過簽署。

### 會寫入什麼

- `app-<build>.ipa`：與 IPA 逐位元組相同的副本，即使你的封存檔僅限擁有者讀取，這份副本仍是所有人皆可讀取（模式 `0644`）。
- `manifest.plist` 與 `feed.json`：依據 IPA 的 `Info.plist` 產生。`version`、`build`、`bundleId` 與 `minimumOSVersion` 分別取自 `CFBundleShortVersionString`、`CFBundleVersion`、`CFBundleIdentifier` 與 `MinimumOSVersion`。`sizeBytes` 與 `sha256` 由同一份副本計算而得。`publishedAt` 為目前的 UTC 時間。
- `index.html`：自成一體的安裝頁面，支援淺色與深色模式，包含標題、bundle identifier、版本與組建編號、大小、發佈時間、版本說明、Channel URL 的內嵌 SVG QR Code，以及安裝連結。標題採用 `CFBundleDisplayName`，若無則用 `CFBundleName`，再沒有則使用 bundle identifier。

接著，舊的安裝套件會被清理到你指定保留的數量，目錄中不相關的檔案則維持原狀。

### 選項

| 選項 | 意義 |
| --- | --- |
| `--ipa <path>` | 要發佈的 IPA。必填。 |
| `--channel-url <url>` | Channel 的 HTTPS URL；會寫入 Feed 與安裝頁面。必填。 |
| `--out <dir>` | 將 Channel 寫入本機目錄。 |
| `--ssh <[user@]host:/remote/dir>` | 透過 SSH 將 Channel 上傳到遠端目錄。`--out` 與 `--ssh` 必須且只能指定其中一個。 |
| `--ipa-url <url>` | 在 `manifest.plist` 中作為套件位址的絕對 HTTPS URL，取代 `<channel URL>/app-<build>.ipa`。適用於放在 CDN 或儲存貯體中的套件。 |
| `--manifest-url <url>` | 作為 Feed 的 `manifestURL` 寫入的絕對 HTTPS URL，取代 Channel 目錄中的 `manifest.plist`。適用於由 Channel 前方的閘道提供的 manifest。 |
| `--commit <sha>` | 以 `commit` 寫入 Feed。 |
| `--notes <text>` 或 `--notes-file <path>` | 以純文字寫入 Feed 的 `releaseNotes`。兩者只能擇一。 |
| `--keep-builds <N>` | 要保留多少個套件，包含新的這一個。預設為 `2`。必須為正整數。 |
| `--ssh-port <port>` | `--ssh` 使用的 SSH 連接埠。`1` 到 `65535`。 |
| `--ssh-option <opt>` | 額外的 `ssh` 選項，以 `-o` 傳入。可重複指定；僅能搭配 `--ssh` 使用。 |
| `--force` | 略過針對現有 Channel 的檢查。 |
| `--json` | 以 JSON 輸出結果。 |

使用 `--json` 時：

```json
{"build":118,"bundleId":"com.example.myapp.dev","channelURL":"https://ota.example.com/my-app-dev/","destination":"/path/to/channel","sha256":"…","sizeBytes":2222,"status":"ok","version":"1.4.0"}
```

### 原子化發佈，目的地不需安裝任何軟體

無論選擇哪種目的地，讀取端都絕不會看到發佈到一半的 Channel，而發佈失敗時也會完整保留先前的版本。

**`--out`** 會在目標旁邊建立新目錄，再以單一次原子化重新命名將其替換上去。要保留的套件以硬連結處理，因此不會重複佔用空間。目標旁的鎖定目錄可防止兩次發佈交錯進行。

**`--ssh`** 以批次模式使用系統的 `ssh` 與 `scp`，因此需要金鑰驗證，且絕不會跳出提示。它會將四個檔案上傳到與目標位於同一檔案系統的暫存目錄，為要保留的套件建立硬連結（檔案系統不允許時改為複製），再用 `mv` 將 Channel 路徑切換到新的發行目錄。從此之後，Channel 路徑就是指向目前發行目錄的符號連結，網頁伺服器的根目錄預設會跟隨這種連結。若在切換前發生任何失敗，暫存目錄會被移除，Channel 維持原樣。遠端主機只需要一個 POSIX shell：不需要 Python、不需要 `plutil`，也不需要一支必須與本機版本保持同步的腳本。

```sh
iosparkle publish --ipa build/MyAppDev.ipa --channel-url https://ota.example.com/my-app-dev \
  --ssh deploy@ota.example.com:/var/www/ota/my-app-dev
```

## `iosparkle verify`

```text
Usage: iosparkle verify --channel-url <url> [--ipa <local.ipa>] [--header "Key: Value"]... [--timeout <seconds>] [--json]
```

完全依照 Host App 與系統安裝程式的方式擷取已發佈的 Channel，並檢查每個部分彼此是否一致。

```sh
iosparkle verify --channel-url https://ota.example.com/my-app-dev --ipa build/MyAppDev.ipa
```

```text
Verified com.example.myapp.dev 1.4.0 (118), 2222 bytes, SHA-256 db4929592b16fb031d1f5261902a741611fd18d995fdc75dc5d85d85da3eb530
```

依序進行：

1. **Feed。** 帶著你的 `--header` 值執行 `GET feed.json`。必須回應 `200` 及有效的 Feed。
2. **Manifest。** 對 manifest URL 執行 `GET`——也就是 Feed 的 `manifestURL`，或 Channel 中的 `manifest.plist`。它必須是 XML 屬性列表，其 `bundle-identifier` 等於 Feed 的 `bundleId`，`bundle-version` 為 Feed 的 `version` 或 `build`，並含有一個使用絕對 HTTPS URL 的 `software-package` 資源。
3. **套件。** 一次串流式 `GET`，帶有 `Accept-Encoding: identity`。回應必須為 `200`，且 `Content-Length` 為正數，若 Feed 提供 `sizeBytes` 則須與之相等；實際收到的位元組數必須等於 `Content-Length`；若 Feed 提供 `sha256`，串流期間計算出的 SHA-256 必須與之相等。
4. **本機 IPA**（使用 `--ipa` 時）。本機檔案的大小與 SHA-256 必須與下載內容相同。

套件一律以 `GET` 擷取，絕不使用 `HEAD`。SigV4 預先簽署 URL 只針對單一方法簽署，對以 `GET` 預先簽署的 URL 送出 `HEAD` 會得到 `403`；而一般的 `GET` 對靜態套件與預先簽署的套件都適用。這也是 `verify` 可以安全地用在搭配動態預先簽署服務的 Channel 上的原因。

使用 `--json` 時：

```json
{"bundleId":"com.example.myapp.dev","build":118,"channelURL":"https://ota.example.com/my-app-dev/","sha256":"…","sizeBytes":2222,"status":"ok","version":"1.4.0"}
```

`verify` 不會檢查 MIME 類型或快取標頭。[自架與私有 Channel](self-hosting.md) 提供了檢查這些項目的三個 `curl` 指令。

## `iosparkle audit-appstore`

```text
Usage: iosparkle audit-appstore <archive-or-ipa-path> [--json]
       iosparkle audit-appstore --path <path> [--json]

Accepts an .xcarchive, .ipa, or .app. Use -- before a positional path starting with '-'.
```

**App Store Audit** 用來證明你即將送審的成品不含任何自我更新程式碼，也不含任何可能洩漏自我更新功能的中繼資料。它會對成品內的 `.app` bundle 執行五項檢查，只有在沒有任何一項失敗時才會以 `0` 結束。

```text
App Store Audit passed — /path/to/build/MyApp.xcarchive
✓ Bundle tree [pass]
✓ Info.plist hygiene [pass]
✓ Mach-O raw bytes [pass]
✓ dSYM symbols [pass]
✓ Provisioning profiles [pass]
```

失敗時，每項發現會列在所屬的檢查下方，並附上它在成品內的路徑：

```text
App Store Audit failed — /path/to/build/MyAppDev.xcarchive
✓ Bundle tree [pass]
✓ Info.plist hygiene [pass]
✗ Mach-O raw bytes [fail]
  MyAppDev: Found 34 raw byte match(es) for iosparkle. Remove the OTA code or strings and rebuild.
  MyAppDev: Found 1 raw byte match(es) for itms-services. Remove the OTA code or strings and rebuild.
  MyAppDev: Found 1 raw byte match(es) for download-manifest. Remove the OTA code or strings and rebuild.
✗ dSYM symbols [fail]
  dSYMs/MyAppDev.app.dSYM/Contents/Resources/DWARF/MyAppDev: Found iOSparkle symbol '…'. Remove iOSparkle from the App Store target.
✓ Provisioning profiles [pass]
```

### 五項檢查

1. **Bundle tree（bundle 目錄樹）。** `.app` 目錄中任何位置的項目名稱都不得包含 `iosparkle`——無論是框架、資源 bundle、App 擴充功能或檔案。比對時忽略大小寫、變音符號與全形字元，因此 `IoSparkle.framework` 與 `ｉＯＳｐａｒｋｌｅ.bundle` 同樣會被抓出來。每個符號連結都會受到檢查：其目標文字不得包含 `iosparkle`，且必須解析到 bundle 內部的位置。懸空、循環以及指向 bundle 外部的連結都會失敗。框架內部的版本化連結（`Versions/Current`）則沒有問題。

2. **Info.plist hygiene（Info.plist 衛生）。** bundle 中的每個 `Info.plist`——App 本身的，以及每個擴充功能、框架與資源 bundle 的——都會被讀取，無論是二進位或 XML 格式。`LSApplicationQueriesSchemes` 與 `CFBundleURLTypes/CFBundleURLSchemes` 都不得宣告 `itms-services`（不分大小寫）。缺少或損毀的 `Info.plist` 會判定為失敗，而不是被略過。iOSparkle 不需要任何這類宣告，因為它是直接開啟安裝 URL，而非查詢該 scheme，所以乾淨的專案不必移除任何東西就能通過。

3. **Mach-O raw bytes（Mach-O 原始位元組）。** 每個檔頭顯示為 Mach-O 的一般檔案——無論是 thin 或 fat、哪一種位元組順序、每一個 slice——都會以原始位元組讀取，並以不分大小寫的方式搜尋 `iosparkle`、`itms-services` 與 `download-manifest`。每一個都必須出現零次。讀取原始位元組正是這項檢查可信的關鍵：Xcode 在封存時會移除本地符號，因此對出貨的二進位檔執行 `nm` 什麼也查不到，然而 `itms-services://?action=download-manifest&url=` 字串常值卻仍留在 `__TEXT,__cstring` 區段中。僅僅與 Mach-O 共用魔術數字的檔案（例如 Java class 檔案）會被辨識出來並略過。

4. **dSYM symbols（dSYM 符號）。** 封存檔 `dSYMs` 目錄中的每個 DWARF 檔案都會以 `xcrun nm -a -j -arch all` 讀取，再以 `xcrun swift-demangle --compact` 還原符號名稱。任何位於 `iOSparkle.` 命名空間的符號都會導致失敗，無論它是以還原後的形式，或是以 mangled 形式（`9iOSparkle`）出現。沒有 dSYM bundle 的 `.xcarchive` 會失敗，並提醒你將 *Debug Information Format* 設為 *DWARF with dSYM File*。對於單獨的 `.ipa` 或 `.app`，會依確切名稱在成品內部及其旁邊尋找配套的 dSYM bundle，若存在就掃描；若都沒有，這項檢查會回報一則提示（advisory）並判定通過。這正是要在 CI 中稽核 `.xcarchive` 的原因：只有它帶有符號。

5. **Provisioning profiles（佈建描述檔）。** bundle 中的每個 `embedded.mobileprovision`——App 本身的以及每個擴充功能的——都會以 `security cms -D` 解碼。若佈建描述檔列出了裝置（`ProvisionedDevices`）、涵蓋所有裝置（`ProvisionsAllDevices`）或允許除錯（`get-task-allow`），檢查就會失敗：這表示送去稽核的是 Development、Ad Hoc 或 In-House 組建，而不是 App Store 組建。沒有佈建描述檔的封存檔會通過。

### 結束代碼與 JSON

沒有任何檢查失敗時，結束代碼為 `0`，否則為 `1`。每項檢查的狀態為 `pass`、`fail` 或 `advisory`；只有 `fail` 會影響結束代碼。

使用 `--json` 時：

```json
{
  "advisories": [],
  "artifactPath": "/path/to/build/MyApp.xcarchive",
  "artifactType": "xcarchive",
  "checks": {
    "bundleTree": { "findings": [], "passed": true, "status": "pass" },
    "dsymSymbols": { "findings": [], "passed": true, "status": "pass" },
    "infoPlist": { "findings": [], "passed": true, "status": "pass" },
    "machOBytes": { "findings": [], "passed": true, "status": "pass" },
    "provisioningProfile": { "findings": [], "passed": true, "status": "pass" }
  },
  "passed": true
}
```

`artifactType` 為 `xcarchive`、`ipa` 或 `app`。每項發現的形式為 `{ "path", "message" }`，Mach-O 位元組比對另外附帶 `marker` 與 `hitCount`。`advisories` 會重複列出每項提示性發現的訊息。

### 產生值得稽核的封存檔

稽核只能為交給它的成品背書，因此要以對抗的方式組建這個成品：先組建開發用封存檔，再於同一個產品目錄中、緊鄰它組建正式出貨的封存檔。Xcode 通常會給每個封存檔各自的產品目錄，這會把開發變體遺留下來的 `iOSparkle.swiftmodule` 藏起來；共用同一個目錄時，出貨封存檔就會緊鄰它編譯，此時單純的 `canImport` 便會誤判。本儲存庫中的 `scripts/ci-verify-audit.sh` 正是對範例專案執行這道關卡。

```sh
DD="$(pwd)/build/DerivedData"                  # absolute: package build steps run from the package's own directory
PRODUCTS="$DD/Build/Products/iphoneos"         # one products directory for every archive
archive() {
  xcodebuild -quiet -project MyApp.xcodeproj -scheme "$1" -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$DD" -archivePath "build/$1.xcarchive" \
    CONFIGURATION_BUILD_DIR="$PRODUCTS" \
    'DWARF_DSYM_FOLDER_PATH=$(BUILD_DIR)/$(CONFIGURATION)$(EFFECTIVE_PLATFORM_NAME)' \
    CODE_SIGNING_ALLOWED=NO archive
}
rm -rf build/*.xcarchive                       # never audit a stale artifact

archive MyAppDev                               # leaves iOSparkle.swiftmodule and iOSparkle.o in $PRODUCTS
archive MyApp                                  # compiles beside them

iosparkle audit-appstore build/MyApp.xcarchive        # must exit 0
iosparkle audit-appstore build/MyAppDev.xcarchive     # positive control: must exit non-zero
```

以下五條規則讓結果具有意義：

- **稽核之前，兩個封存檔都必須以 `0` 結束。** 連結步驟失敗會留下不完整的 bundle，而對這種殘留物的稽核會因為錯誤的理由而通過。
- **先刪除過時的封存檔**，並稽核 `.xcarchive` 而非匯出的 `.ipa`，這樣 dSYM 符號檢查才會執行。即使共用產品目錄，`DWARF_DSYM_FOLDER_PATH` 這一行也能讓每個封存檔的 dSYM 依然可被收集。
- **保留陽性對照。** 稽核開發用封存檔必須失敗。如果它通過了，代表稽核形同盲目，出貨封存檔的稽核通過也就證明不了任何事。
- **共用產品目錄，並使用絕對路徑。** 讓這道關卡可信的正是 `CONFIGURATION_BUILD_DIR`：少了它，每個封存檔都在自己的目錄中編譯，永遠看不到遺留的模組。路徑必須是絕對路徑，因為本機套件的組建步驟是在套件自身的目錄中執行，相對路徑會以該目錄為基準解析。
- **稽核封存檔，而不是單獨的 `.app`。** 封存檔中的二進位檔已移除符號且帶有 dSYM，因此五項檢查都會執行。一般組建產生的未移除符號 `.app` 仍帶有除錯路徑，而名稱中含有 `iosparkle` 的檢出目錄會讓原始位元組檢查因無害的字串而誤報。

### 在 CI 中

```sh
set -eu
CHANNEL=https://ota.example.com/my-app-dev
DD="$(pwd)/build/DerivedData"                  # absolute: CONFIGURATION_BUILD_DIR below must be too
X="xcodebuild -project MyApp.xcodeproj -derivedDataPath $DD"
BUILD=$(iosparkle next-build --channel-url "$CHANNEL")

# Publish the development build.
$X -scheme MyAppDev -configuration Release archive -archivePath build/MyAppDev.xcarchive CURRENT_PROJECT_VERSION="$BUILD"
xcodebuild -archivePath build/MyAppDev.xcarchive -exportPath build/MyAppDev \
  -exportOptionsPlist ExportOptions-development.plist exportArchive
iosparkle publish --ipa build/MyAppDev/MyAppDev.ipa --channel-url "$CHANNEL" \
  --out ./channel --commit "$GITHUB_SHA" --notes-file notes.txt
# upload ./channel/* to the Channel, then:
iosparkle verify --channel-url "$CHANNEL" --ipa build/MyAppDev/MyAppDev.ipa

# Gate the App Store build: both archives in one products directory, development first.
PRODUCTS="$DD/Build/Products/iphoneos"
archive() {
  xcodebuild -quiet -project MyApp.xcodeproj -scheme "$1" -configuration Release -derivedDataPath "$DD" \
    -destination 'generic/platform=iOS' -archivePath "build/$2.xcarchive" CONFIGURATION_BUILD_DIR="$PRODUCTS" \
    'DWARF_DSYM_FOLDER_PATH=$(BUILD_DIR)/$(CONFIGURATION)$(EFFECTIVE_PLATFORM_NAME)' CODE_SIGNING_ALLOWED=NO archive
}
rm -rf build/MyApp.xcarchive build/MyAppDev-gate.xcarchive
archive MyAppDev MyAppDev-gate
archive MyApp MyApp
iosparkle audit-appstore build/MyApp.xcarchive                              # must exit 0
iosparkle audit-appstore build/MyAppDev-gate.xcarchive && exit 1 || true    # positive control: must fail
```

檢查的兩個方向相輔相成，並在每個 pull request 上執行：出貨封存檔必須通過，開發用封存檔必須失敗。`scripts/ci-verify-audit.sh` 對 `Examples/` 中的兩個範例專案做的正是這件事。
