# 快速上手

iOSparkle 為 iOS 或 iPadOS App 的開發組建提供無線（OTA）自我更新功能。這個程式庫絕不會進入 App Store 組建：只有開發變體會連結它，每一處使用都包在明確的編譯條件之內，而 **App Store Audit**（上架合規稽核）會證明要上架的封存檔中沒有任何殘留。

整個整合流程只有五個步驟：

1. [選擇隔離模式](#1-選擇隔離模式)
2. [用 `#if IOSPARKLE_ENABLED` 包住每一處使用](#2-紅線if-iosparkle_enabled)
3. [整合三行程式碼](#3-整合程式碼)
4. [將第一個組建發佈到 Channel（更新頻道）](#4-發佈第一個組建)
5. [執行 App Store Audit](#5-執行-app-store-audit必要步驟)

## 事前準備

- Xcode 16 或更新版本。此套件使用 `swift-tools-version: 6.0`，支援 iOS 16.0 及更新版本。
- 一個 Apple Developer 團隊，以及一台可以從 Xcode 執行 App 的裝置。OTA 安裝需要列有該裝置的 Development 或 Ad Hoc 佈建描述檔，因此你發佈的組建不能使用 App Store 簽署。
- 一個能透過 HTTPS 提供四個靜態檔案的位置。任何靜態託管服務都可以；請參閱[自架與私有 Channel](self-hosting.md)。
- `iosparkle` 命令列工具（macOS 13 或更新版本）。從[最新的 GitHub Release](https://github.com/justinyanme/iOSparkle/releases/latest) 下載已簽署並經過公證的通用二進位檔，並驗證其總和檢查碼：

  ```sh
  curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/iosparkle-macos-universal.tar.gz
  curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/SHA256SUMS
  shasum -a 256 --check SHA256SUMS
  tar -xzf iosparkle-macos-universal.tar.gz
  ```

  將 `iosparkle` 移到你的 `PATH` 中（例如 `mkdir -p "$HOME/.local/bin" && mv iosparkle "$HOME/.local/bin/"`），或是在原始碼的 checkout 中以 `swift build -c release --package-path cli` 自行組建（請參閱 [CLI 與 App Store Audit](cli-and-audit.md#安裝)）。

本章中，要上架的 App 是 `MyApp`（`com.example.myapp`），開發版 App 是 `MyAppDev`（`com.example.myapp.dev`），Channel 位於 `https://ota.example.com/my-app-dev/`。

## 1. 選擇隔離模式

兩種模式都能讓 iOSparkle 完全不碰 `MyApp`。擇一即可。

### 雙 Target 隔離（建議）

兩個 App 目標共用同一份原始碼。只有開發目標宣告 `iOSparkle` 套件相依性。

| | `MyApp`（上架 App Store） | `MyAppDev`（接收 OTA 更新） |
| --- | --- | --- |
| 原始碼 | 共用 | 共用 |
| Bundle ID | `com.example.myapp` | `com.example.myapp.dev` |
| `iOSparkle` 套件相依性 | 無 | 已連結 |
| `SWIFT_ACTIVE_COMPILATION_CONDITIONS`（Debug 與 Release） | *（維持不變）* | `$(inherited) IOSPARKLE_ENABLED` |

在 Xcode 中這樣設定：

1. 選取 `MyApp` 目標，選擇 **Edit ▸ Duplicate**，再選 **Duplicate Only**。將副本重新命名為 `MyAppDev`，並把它的 Bundle ID 改為 `com.example.myapp.dev`。
2. 選擇 **File ▸ Add Package Dependencies…**，加入 `iOSparkle` 套件（`https://github.com/justinyanme/iOSparkle.git`），並在 **Add to Target** 中只選取 `MyAppDev`。
3. 在 `MyAppDev` 的組建設定中，為 `Debug` 與 `Release` **兩者**都將 **Swift Active Compilation Conditions** 設為 `$(inherited) IOSPARKLE_ENABLED`。`MyApp` 維持原狀。

`MyAppDev` 是一般的 App 目標：給它專屬的圖示與顯示名稱，兩個 App 在裝置上就能一眼分辨。

### 單 Target 多設定

如果無法新增第二個目標，就保留單一目標，並為 OTA 組建新增一個設定。

1. 在專案編輯器中選取專案，然後開啟 **Info ▸ Configurations**。複製 `Release` 並將副本命名為 `DevOTA`。它會從 `Release` 繼承 `-O`。
2. 為該目標加入 `iOSparkle` 套件相依性。
3. 在該目標上設定以下組建設定：

| 設定項目 | `Debug` | `DevOTA` | `Release` |
| --- | --- | --- | --- |
| `SWIFT_ACTIVE_COMPILATION_CONDITIONS` | `$(inherited) DEBUG IOSPARKLE_ENABLED` | `IOSPARKLE_ENABLED` | *（不得包含 `IOSPARKLE_ENABLED`）* |
| `PRODUCT_BUNDLE_IDENTIFIER` | `com.example.myapp.dev` | `com.example.myapp.dev` | `com.example.myapp` |
| `EXCLUDED_SOURCE_FILE_NAMES` | — | — | `iOSparkle.o` |

以 Xcode 的條件式寫法表示：

```text
SWIFT_ACTIVE_COMPILATION_CONDITIONS[config=Debug]   = $(inherited) DEBUG IOSPARKLE_ENABLED
SWIFT_ACTIVE_COMPILATION_CONDITIONS[config=DevOTA]  = IOSPARKLE_ENABLED
PRODUCT_BUNDLE_IDENTIFIER[config=Debug]             = com.example.myapp.dev
PRODUCT_BUNDLE_IDENTIFIER[config=DevOTA]            = com.example.myapp.dev
EXCLUDED_SOURCE_FILE_NAMES[config=Release]          = iOSparkle.o
```

`Debug` 同樣會連結 iOSparkle，因此它也要使用 `.dev` 識別碼：若使用 App Store 的識別碼，它取得的 Feed（發佈清單）中的 `bundleId` 將永遠無法相符，而且在裝置上還會與 App Store 組建衝突。

`Release` 仍然看得到這個套件相依性，所以 `iOSparkle` 模組會被編譯；但整個程式庫是單一 SwiftPM 目標，Xcode 會將它編譯成單一目的檔 `iOSparkle.o`。在 `Release` 中排除這一個檔案後，就沒有任何東西需要連結或嵌入。[步驟 5](#5-執行-app-store-audit必要步驟) 中的 App Store Audit 會在每次封存時驗證這一點。

### 為什麼要使用獨立的 `.dev` Bundle ID

如果裝置上已安裝的 App 與 OTA 套件的 Bundle ID 相同，iOS 會拒絕覆蓋安裝，除非已安裝的 App 本身也是透過佈建描述檔安裝的。App Store 或 TestFlight 組建並不是，因此若共用同一個識別碼：

- 已安裝 App Store 組建的測試人員必須先刪除它（失去所有本機資料），才能安裝 OTA 組建。
- App Store 組建與 OTA 組建永遠無法在同一台裝置上並存。

改用 `com.example.myapp.dev` 後，兩個 App 可以並存，而每次 OTA 更新都會就地取代前一個 OTA 組建，並保留 App 容器。所有連結 iOSparkle 的設定都應使用 `.dev` 識別碼。

## 2. 紅線：`#if IOSPARKLE_ENABLED`

每一條 `import iOSparkle`，以及對其型別的每一處使用，都必須放在明確的條件之內：

```swift
#if IOSPARKLE_ENABLED
import iOSparkle
#endif
```

這個條件必須由你自行定義，而且只在開發變體中定義：可以是 `IOSPARKLE_ENABLED`，也可以是專案中既有的開發旗標。

**絕對不要只用 `#if canImport(iOSparkle)` 來包住 iOSparkle。** Xcode 會將組建產物目錄加入所有共用該目錄之目標的模組搜尋路徑。只要組建過一次 `MyAppDev`，`iOSparkle.swiftmodule` 就會留在那裡，於是沒有連結 `iOSparkle.o` 的 `MyApp` 會將 `canImport(iOSparkle)` 判定為 `true`：

- 在 `Debug` 中，`MyApp` 會因 `Undefined symbols` 而連結失敗。
- 在 `Release`（`-O`，全模組最佳化）中，編譯器會讀取那個過時模組的序列化 SIL，並跨越模組邊界內嵌 iOSparkle 的程式碼，包括 `itms-services://?action=download-manifest&url=` 字面值，直接寫進要上架的二進位檔。視被包住的程式碼涉及哪些內容而定，你會遇到連結錯誤；更糟的是，組建以 `0` 結束、沒有任何警告，卻帶著只有 App Store Audit 才抓得到的 App Store 殘留上架。

明確的條件不會以這種方式失靈：它只由開發變體本身的組建設定定義。

## 3. 整合程式碼

三行程式碼就能完成。`IOSparkleUpdater` 隔離於 `@MainActor`，因此要在主 actor 型別中建立它：SwiftUI 的 `App` 或 `View`、`UIResponder` 的子類別（例如場景委派），或是你自行標記為 `@MainActor` 的型別。

### SwiftUI

```swift
import SwiftUI

#if IOSPARKLE_ENABLED
import iOSparkle

@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(channelURL: URL(string: "https://ota.example.com/my-app-dev")!)  // 1
}
#endif

@main
struct MyAppDevApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                #if IOSPARKLE_ENABLED
                .iOSparkleUpdater(Updates.updater)  // 2: starts automatic checks when the view appears
                #endif
        }
    }
}

struct SettingsView: View {
    var body: some View {
        Form {
            #if IOSPARKLE_ENABLED
            IOSparkleDebugSection(updater: Updates.updater)  // 3: status, Update / Reinstall, diagnostics
            #endif
        }
    }
}
```

`.iOSparkleUpdater(_:)` 會在視圖出現時呼叫 `startAutomaticChecks()`；之後更新器會自行觀察場景的啟用。`IOSparkleDebugSection` 是用於 `Form` 或 `List` 的 `Section`，並透過 `NavigationStack` 推入它的詳細畫面。

### UIKit

```swift
import UIKit

#if IOSPARKLE_ENABLED
import iOSparkle

@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(channelURL: URL(string: "https://ota.example.com/my-app-dev")!)  // 1
}
#endif

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UINavigationController(rootViewController: SettingsViewController())
        self.window = window
        window.makeKeyAndVisible()
        #if IOSPARKLE_ENABLED
        Updates.updater.startAutomaticChecks()  // 2
        #endif
    }
}

final class SettingsViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Settings"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Developer Updates", style: .plain, target: self, action: #selector(showDeveloperUpdates)
        )
    }

    @objc private func showDeveloperUpdates() {
        #if IOSPARKLE_ENABLED
        navigationController?.pushViewController(  // 3: push inside a navigation controller
            IOSparkleDebugViewController(updater: Updates.updater), animated: true)
        #endif
    }
}
```

如此一來，執行 `MyAppDev` Release 組建的裝置每次回到前景時都會檢查 Channel（最多每 30 秒一次），有較新的組建時會顯示系統提示框，並在使用者點一下 **更新** 後安裝。**開發版更新**（Developer Updates）畫面會顯示已安裝與已發佈的組建，並提供 **立即檢查**、**更新** 與 **重新安裝**。

若要在從 Xcode 執行的裝置上看到實際效果，請開啟 **開發版更新** 並點一下 **立即檢查**。Debug 組建刻意關閉自動提示；[疑難排解](troubleshooting.md)說明了更新器刻意保持沉默的每一種情況。

[Host App SDK 與無頭 API](client-sdk.md) 一章介紹了設定方式（私有 Channel 的標頭、忙碌旗標、結束掛鉤），以及如何以 Host App（宿主 App）自己的 UI 取代內建提示框。

## 4. 發佈第一個組建

要發佈的組建應該是以 **Release** 設定（單 Target 方案中為 `DevOTA`）從 `MyAppDev` 封存而成。從 Channel 安裝的 `-O` 組建，正是更新器視為正式環境的變體：自動檢查處於開啟狀態。

1. 先保留組建編號，再用它進行組建。

   ```sh
   CHANNEL=https://ota.example.com/my-app-dev
   BUILD=$(iosparkle next-build --channel-url "$CHANNEL")     # 1 for a new Channel
   ```

   ```sh
   xcodebuild -project MyApp.xcodeproj -scheme MyAppDev -configuration Release \
     -derivedDataPath build/DerivedData -archivePath build/MyAppDev.xcarchive \
     archive CURRENT_PROJECT_VERSION="$BUILD"
   ```

2. 匯出以開發用途簽署的 IPA。`ExportOptions.plist`：

   ```xml
   <?xml version="1.0" encoding="UTF-8"?>
   <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
   <plist version="1.0">
   <dict>
     <key>method</key>
     <string>development</string>
     <key>signingStyle</key>
     <string>automatic</string>
     <key>teamID</key>
     <string>YOURTEAMID</string>
   </dict>
   </plist>
   ```

   ```sh
   xcodebuild -archivePath build/MyAppDev.xcarchive -exportPath build/MyAppDev \
     -exportOptionsPlist ExportOptions.plist exportArchive
   ```

   若要進行 Ad Hoc 匯出，請將 method 設為 `release-testing`。App Store 匯出不含裝置清單，無法無線安裝；`iosparkle publish` 會拒絕它。

3. 發佈。所有內容都在你的 Mac 上產生；目的地只負責儲存檔案。

   ```sh
   iosparkle publish --ipa build/MyAppDev/MyAppDev.ipa --channel-url "$CHANNEL" \
     --out ./channel --commit "$GIT_COMMIT" --notes-file notes.txt
   ```

   將 `./channel` 上傳到 Channel 所在位置，或改用 `--ssh deploy@ota.example.com:/var/www/ota/my-app-dev` 取代 `--out`，讓 `publish` 透過 SSH 完成上傳。

4. 進行端對端驗證。

   ```sh
   iosparkle verify --channel-url "$CHANNEL" --ipa build/MyAppDev/MyAppDev.ipa
   ```

5. 在裝置上用 Safari 開啟 `https://ota.example.com/my-app-dev/` 並點一下 **Install**，完成首次安裝。之後的每次更新都會透過 App 本身送達。

Channel 目錄、Feed 檔案與安裝資訊清單的規格請見[靜態 Feed 與 Channel 規格](channel-and-feed-spec.md)；所有指令與參數請見 [CLI 與 App Store Audit](cli-and-audit.md)。

## 5. 執行 App Store Audit（必要步驟）

只有當要上架的封存檔通過 App Store Audit，整合才算完成。在同一個 `DerivedData` 中先封存 `MyAppDev`，再封存 `MyApp`，並讓兩個封存檔共用同一個產物目錄。Xcode 通常會為每個封存檔分配各自的產物目錄，這會把 `MyAppDev` 留下的 `iOSparkle.swiftmodule` 藏起來；使用共用目錄後，`MyApp` 就緊鄰著它編譯——這正是單用 `canImport` 會失靈的情境——而稽核仍然針對真實的封存檔執行，也就是經過剝除並附有 dSYM 的封存檔。這與本儲存庫自身 CI 所執行的關卡完全相同。

```sh
DD="$(pwd)/build/DerivedData"                  # absolute: package build steps run from the package's own directory
PRODUCTS="$DD/Build/Products/iphoneos"         # one products directory for both archives
archive() {
  xcodebuild -quiet -project MyApp.xcodeproj -scheme "$1" -configuration "$2" \
    -destination 'generic/platform=iOS' -derivedDataPath "$DD" -archivePath "build/$1-$2.xcarchive" \
    CONFIGURATION_BUILD_DIR="$PRODUCTS" \
    'DWARF_DSYM_FOLDER_PATH=$(BUILD_DIR)/$(CONFIGURATION)$(EFFECTIVE_PLATFORM_NAME)' \
    CODE_SIGNING_ALLOWED=NO archive
}

rm -rf build/*.xcarchive                       # never audit a stale artifact
archive MyAppDev Release                       # leaves iOSparkle.swiftmodule in $PRODUCTS
archive MyApp Release                          # must build, and stay clean, beside it

iosparkle audit-appstore build/MyApp-Release.xcarchive && echo "zero residue"
```

在稽核任何內容之前，兩個封存檔都必須以 `0` 結束：連結步驟失敗會留下不完整的 `.app`，而對這個殘留物進行稽核會因錯誤的理由而通過。`CODE_SIGNING_ALLOWED=NO` 會略過簽署，稽核並不需要簽署。`DWARF_DSYM_FOLDER_PATH` 這一行讓每個封存檔的 dSYM 留在 Xcode 收集它們的位置，因此請稽核 `.xcarchive` 而非匯出的 `.ipa`，這樣符號檢查也會執行。在單 Target 方案中，請先以 `archive MyApp DevOTA` 封存這唯一的 scheme。

為了確認稽核沒有失明，也請對開發用封存檔執行一次：`iosparkle audit-appstore build/MyAppDev-Release.xcarchive` 必須**失敗**。

每次變更目標、設定或套件相依性後，都要重新通過這道關卡。[CLI 與 App Store Audit](cli-and-audit.md) 一章說明了五項檢查，而給程式設計代理使用的現成工作流程請見 [`skills/iosparkle-integrate`](../../skills/iosparkle-integrate/SKILL.md)。
