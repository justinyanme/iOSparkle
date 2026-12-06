# Host App SDK 與無頭 API

`iOSparkle` 是單一的 SwiftPM 函式庫目標：沒有資源、沒有第三方相依套件，支援 iOS 16 以上版本。只要一個物件 `IOSparkleUpdater`，它負責抓取 Feed、判斷某個組建能否安裝、顯示更新，並把安裝交給 iOS 處理。請在你明確宣告的編譯條件之後匯入它（參閱[快速上手](quickstart.md)）。

```swift
#if IOSPARKLE_ENABLED
import iOSparkle
#endif
```

除非另有說明，本章出現的所有名稱都是公開 API。

```swift
@MainActor
public final class IOSparkleUpdater: ObservableObject
```

## 建立更新器

```swift
@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/my-app-dev")!,
        configuration: .init(feedHeaders: ["Authorization": "Bearer <token>"])  // optional
    )
}
```

`channelURL` 是 Channel 目錄。若缺少結尾斜線會自動補上，正規化後的值會以 `updater.channelURL` 公開。Feed 一律從 `<channelURL>feed.json` 讀取。

`IOSparkleUpdater` 標註了 `@MainActor`，同時也是 `ObservableObject`，因此必須在 main actor 上建立與使用。在 SwiftUI 中以 `@StateObject` 或 `@ObservedObject` 持有它；在 UIKit 中則用 Combine 訂閱 `updater.$state`。

## 可觀察狀態

```swift
@Published public private(set) var state: IOSparkleUpdater.State
public let channelURL: URL
public var localVersion: String?   // CFBundleShortVersionString of the running app
public var localBuild: Int?        // CFBundleVersion of the running app, as an integer
public var dismissedBuild: Int?    // the build the user chose Later for, if any
```

### `State`

```swift
public enum State: Sendable, Equatable {
    case idle
    case checking
    case updateAvailable(Release, Installability)
    case upToDate(Release?, Installability)
    case unavailable
}
```

| case | 意義 |
| --- | --- |
| `idle` | 尚未有任何一次檢查完成。 |
| `checking` | 有一個 Feed 請求正在進行中。 |
| `updateAvailable(release, installability)` | `release.build` 大於本機的組建編號。 |
| `upToDate(release, installability)` | Feed 中的組建並沒有比較新。release 會被保留，以便重新安裝。 |
| `unavailable` | 手動檢查失敗：沒有回傳 HTTP `200`、發生網路錯誤，或 Feed 格式有誤、是為另一個 bundle 撰寫的、或使用了較新的 schema。 |

自行繪製 UI 時，有兩條規則值得了解：

- **自動**檢查失敗時會還原先前的狀態，而不是顯示 `.unavailable`，因此不穩定的網路連線絕不會抹除已經找到的更新。
- `schemaVersion` 大於 `1` 的 Feed 也會以相同方式忽略：它並不是格式有誤，只是比這個更新器能理解的版本更新而已。

### `Release`

與 Channel 中 `feed.json` 一一對應的映像：

```swift
public struct Release: Sendable, Equatable {
    public let bundleId: String
    public let version: String
    public let build: Int
    public let manifestURL: URL
    public let publishedAt: Date?
    public let commit: String?
    public let minimumOSVersion: String?
    public let releaseNotes: String?
    public let sizeBytes: Int64?
    public let sha256: String?
}
```

`manifestURL` 一律是絕對的 `https` URL：若 Feed 有提供 `manifestURL` 就使用它，否則使用 Channel 目錄中的 `manifest.plist`。

### `Installability`

```swift
public enum Installability: Sendable, Equatable {
    case installable
    case simulatorUnsupported
    case incompatibleOS(minimumVersion: String)
}
```

`installability(for: release)` 可以針對任何 release 回報結果，不論是現在還是之後。首先檢查是否為模擬器；接著將裝置的系統版本與 `release.minimumOSVersion` 逐段比較，缺少的段落視為零（`17` 與 `17.0` 相等）。如果 `minimumOSVersion` 不是以點分隔的數字，例如 `17..0`，該 release 就會被判定為無法安裝。

## `Configuration`

```swift
public struct Configuration: Sendable {
    public var throttleInterval: Duration
    public var requestTimeout: TimeInterval
    public var feedHeaders: (@Sendable () async -> [String: String])?
    public var presentsAutomaticAlert: Bool
    public var allowsAutomaticChecksInDebugBuilds: Bool
    public var isBusy: (@MainActor () -> Bool)?
    public var customUpdatePresenter: (@MainActor (Release, IOSparkleUpdater) -> Void)?
    public var beforeExitForInstall: (@MainActor () async -> Void)?
    public var exitHookTimeout: Duration
}
```

| 屬性 | 預設值 | 用途 |
| --- | --- | --- |
| `throttleInterval` | `.seconds(30)` | 兩次自動檢查之間的最短間隔，以 `ContinuousClock` 計時，因此裝置休眠時仍會持續計時。手動檢查一律不受節流限制。 |
| `requestTimeout` | `4` | Feed 請求的逾時秒數。逾時或裝置離線時，檢查會靜默結束。 |
| `feedHeaders` | `nil` | 加到每個 `feed.json` 請求上的請求標頭。每次請求都會重新呼叫這個 closure，因此可以在其中更新 token。 |
| `presentsAutomaticAlert` | `true` | 設為 `false` 只會關閉內建的自動提示視窗（也就是 `UIAlertController`），其他一概不受影響。此時更新器只會更新 `state`。開發版更新元件（`IOSparkleDebugSection`、`IOSparkleDebugView`、`IOSparkleDebugViewController`）由你自行嵌入，並且照常運作。 |
| `allowsAutomaticChecksInDebugBuilds` | `false` | 設為 `true`，即可在從 Xcode 執行的 `DEBUG` 組建中啟用自動檢查。 |
| `isBusy` | `nil` | 當 App 正處於不能被提示視窗打斷的流程時回傳 `true`。它是四道顯示門檻中的最後一道，會在自動檢查找到較新且可安裝的組建時求值。它絕不會改變 `state`。 |
| `customUpdatePresenter` | `nil` | 取代內建提示視窗。通過同樣的四道顯示門檻後，以 release 與更新器作為參數呼叫。優先於 `presentsAutomaticAlert`。 |
| `beforeExitForInstall` | `nil` | 在 iOS 接受安裝請求之後、行程結束之前執行。請在這裡把狀態寫出保存。 |
| `exitHookTimeout` | `.seconds(2)` | `beforeExitForInstall` 最多可以執行多久。參閱[安裝](#安裝)。 |

`feedHeaders` 只用於 Feed 請求。這個請求由 Host App 發出，而 Host App 是整個流程中唯一能夠傳送標頭的一方；iOS 會自行取得 manifest 與安裝套件，不附帶任何東西。[自架與私有 Channel](self-hosting.md) 說明了如何將標頭與短效期的 manifest 連結搭配使用。

`Configuration` 還有第二個初始化方法，其 `feedHeaders` 參數是一般的 `[String: String]`，上面的範例用的就是它。

## 生命週期

```swift
public func startAutomaticChecks()
public func stopAutomaticChecks()

@discardableResult
public func refreshNow() async -> Release?
```

`startAutomaticChecks()` 會開始觀察 scene 的生命週期事件：

- 每當有 scene 啟用就會開始一次檢查；若呼叫時已經有處於作用中的 window scene，則會立即檢查。
- 當 scene 停用或進入背景時，進行中的檢查會被取消，並還原先前的狀態。
- 同一時間最多只會執行一次檢查，且自動檢查會遵守 `throttleInterval`。
- 重複呼叫並無害處。`stopAutomaticChecks()` 會移除觀察並取消進行中的自動檢查。釋放更新器也有同樣的效果。

在 SwiftUI 中，`.iOSparkleUpdater(updater)` 就等於 `onAppear { updater.startAutomaticChecks() }`。不論使用哪一套 UI 框架，都不需要在 scene delegate 中轉發任何事件。

`refreshNow()` 會立即檢查 Feed，不管目前的節流狀態，而且絕不顯示 UI。它會回傳找到的 `Release`，若檢查失敗或被取消則回傳 `nil`。發起新的檢查會取代正在進行中的檢查。

## 一次檢查會做什麼

1. **請求。** 以 `reloadIgnoringLocalAndRemoteCacheData`、`requestTimeout` 與 `feedHeaders` 發出 `GET <channelURL>feed.json`。它使用一個沒有快取、cookie 儲存區與認證資訊儲存區的暫時性（ephemeral）`URLSession`，且只有在重新導向的目標是 `https` 時才會跟隨。
2. **驗證。** 回應必須是 HTTP `200`，Feed 必須能以 schema 版本 `1` 解碼，`bundleId` 必須等於 `Bundle.main.bundleIdentifier`，manifest URL 必須是 `https`。Channel URL 本身也必須是 `https`；否則不會發出任何請求。
3. **判定。** `state` 會變成 `.updateAvailable` 或 `.upToDate`，並帶有 release 及其 `Installability`。
4. **顯示**（僅限自動檢查，且僅針對較新且可安裝的組建）：通過各道門檻後，若有設定 `customUpdatePresenter` 就呼叫它，否則在 `presentsAutomaticAlert` 為真時顯示內建提示視窗。

顯示門檻依下列順序執行，與更新器的 `presentAutomaticUpdate(_:)` 完全一致：App 不在安裝過程中（`!isInstalling`）；行程不是測試宿主（`!isRunningTests()`）；該組建不是使用者按下 **稍後** 而略過的那一個（`dismissedBuild != release.build`）；以及 `isBusy?() != true`。全部通過後，才會在有設定 `customUpdatePresenter` 時呼叫它，或在 `presentsAutomaticAlert` 為 `true` 時顯示內建提示視窗。

這些門檻只用於自動顯示。`refreshNow()` 與開發版更新元件從不參考它們，也沒有任何門檻會改變 `state`。這對無頭 UI 有個重要影響：當 `presentsAutomaticAlert` 設為 `false` 且沒有 `customUpdatePresenter` 時，門檻仍會求值，但不論結果如何都不會顯示任何東西，因此 `isBusy` 沒有任何可觀察的效果——`state` 照樣會變成 `.updateAvailable`。無頭 UI 要嘛自行套用忙碌旗標（參閱[無頭模式](#無頭模式)），要嘛改用 `customUpdatePresenter`，讓門檻替它把關。

## 執行環境矩陣

更新器會在五種情況下自行調整行為。在所有情況下，手動路徑——`refreshNow()` 與開發版更新元件——都能照常運作。

| Host App 在哪裡執行 | 自動檢查與提示視窗 | `installability(for:)` |
| --- | --- | --- |
| 實機，從 Channel 安裝（`-O` 組建） | 開啟：每次 scene 啟用時檢查，節流 30 秒 | `.installable`；低於 `minimumOSVersion` 時為 `.incompatibleOS` |
| 實機，從 Xcode 執行（`Debug`，已定義 `DEBUG`） | 預設關閉；設定 `allowsAutomaticChecksInDebugBuilds: true` 後開啟 | `.installable` |
| iOS 模擬器 | 關閉 | `.simulatorUnsupported` |
| 裝置的系統版本低於 `minimumOSVersion` | 仍會檢查 Feed 讓 `state` 保持最新，但不顯示提示視窗 | `.incompatibleOS(minimumVersion:)` |
| XCTest 或 UI Test 宿主（由 `XCUIApplication` 啟動） | 關閉，且永遠不會自動顯示任何東西 | 正常計算 |

`DEBUG` 是編譯後函式庫的屬性，而不是你 App 本身 `#if DEBUG` 程式碼的屬性：只有在 `iOSparkle` 模組以 Xcode 的 `Debug` 設定（`-Onone`）編譯時才會定義它。從 `Release` 複製而來的設定（例如 `DevOTA`）會以 `-O` 且不帶 `DEBUG` 的方式編譯這個函式庫，因此從 Channel 安裝的 OTA 組建，行為與第一列相同。

測試宿主是透過以下方式辨識：行程的 `XCTestConfigurationFilePath`、`XCTestSessionIdentifier` 或 `XCTestBundlePath`，`DYLD_INSERT_LIBRARIES` 中的 `XCT` 函式庫，或是存在 `XCTestCase`、`XCTAutomationSession`、`XCTTargetBootstrap` 這些類別。[疑難排解](troubleshooting.md)列出了更新器可能保持沉默的所有原因。

## 內建 UI

### 自動提示視窗

內建的呈現器會顯示一個標題為 **有可用更新**（英文介面為 **Update Available**）的 `UIAlertController`。

- 訊息以一行結構化資訊開頭，例如 `1.4.0 (118) · 79806e2`：依序為版本、組建編號與提交雜湊的前七個字元；若 Feed 有提供下載大小，後面也會附上（以 `ByteCountFormatter` 格式化，因此實際文字依裝置而定）。Feed 未提供的部分會省略。若 Feed 含有 `releaseNotes`，後面會接著最多六行、280 個字元的純文字。
- **稍後**（`UIAlertAction.Style.cancel`）會針對該組建呼叫 `dismissUpdate(build:)`。**更新**（偏好動作）會呼叫 `installUpdate()`。
- 在顯示任何內容之前，更新器會在 App 處於 `.foregroundActive` 狀態的 window scene 中找出 key window，並走訪其根視圖控制器底下的整個視圖控制器樹。只要有任何控制器正在呈現或關閉另一個控制器、本身正被呈現或關閉，或正處於轉場之中，這次檢查就會略過提示視窗。`state` 仍然是 `.updateAvailable`，節流間隔過後的下一次自動檢查會再試一次。

只有在 `isBusy` 與略過門檻都通過之後才會去查看視窗，因此忙碌中或已略過該組建的 App 絕不會碰到視圖階層。

### 開發版更新元件

三個元件涵蓋面向開發者的部分：兩個 SwiftUI 視圖，以及一個承載其中之一的 UIKit 視圖控制器。它們在上述矩陣的每一種執行環境中都能運作，且絕不會啟動自動檢查。

| 元件 | 顯示內容 |
| --- | --- |
| `IOSparkleDebugSection(updater:)` | 用於 `Form` 或 `List` 的 `Section`：一列狀態、主要動作，以及一個通往詳細資訊畫面的 **開發版更新** 連結。區段標題：**頻道更新清單**。 |
| `IOSparkleDebugView(updater:)` | 詳細資訊畫面：同樣的狀態與動作、**已安裝組建**（版本、組建編號、bundle ID）、**頻道更新清單**（版本、組建編號、發佈日期、最低 iOS 版本、下載大小、附複製按鈕的提交雜湊）、**開啟頻道頁面**、已略過的組建，以及 **重設已略過的更新**。 |
| `IOSparkleDebugViewController(updater:)` | 承載 `IOSparkleDebugView` 的 UIKit 視圖控制器。將它 push 到 `UINavigationController` 上即可。 |

主要動作會隨狀態改變：尚未載入或無法使用時為 **立即檢查**；有較新且可安裝的組建時為 **更新**；目前組建與 Feed 相符時為 **重新安裝**；在模擬器上或系統版本不相容時，是一列顯示原因的停用項目；檢查期間則顯示進度指示器。這些元件出現時會重新整理 Feed，並略過自動檢查的節流。

**開啟頻道頁面** 會呼叫 `openChannelPage()`，在 Safari 中開啟 Channel URL。

### 預覽

`IOSparkleUpdater.preview(state:)` 會建立一個狀態已預先設定並凍結的更新器。它絕不存取網路、絕不啟動檢查，也會忽略略過紀錄的永久保存，因此可以安心用於 SwiftUI 預覽與單元測試。

```swift
let sample = IOSparkleUpdater.Release(
    bundleId: "com.example.myapp.dev", version: "1.4.0", build: 118,
    manifestURL: URL(string: "https://ota.example.com/my-app-dev/manifest.plist")!,
    commit: "79806e2e", releaseNotes: "Plain-text summary", sizeBytes: 25_629_710
)

#Preview("Update available") {
    IOSparkleDebugSection(updater: .preview(state: .updateAvailable(sample, .installable)))
}
```

它的完整簽章：

```swift
public static func preview(
    state: State,
    channelURL: URL = URL(string: "https://ota.example.com/app-dev/")!,
    localVersion: String = "1.0.0",
    localBuild: Int = 100,
    dismissedBuild: Int? = nil
) -> IOSparkleUpdater
```

### 在地化

每一條內建字串都有英文、簡體中文與繁體中文版本，以一般 Swift 程式碼的形式編譯進函式庫。語言取 `Bundle.main.preferredLocalizations` 中第一個相符的項目，其次是 `Locale.preferredLanguages`，都不相符時退回英文。單獨的 `zh` 會解析為簡體中文；`zh-TW`、`zh-HK` 與 `zh-MO` 會解析為繁體中文。

## 無頭模式

若要繪製自己的 UI，請將 `presentsAutomaticAlert` 設為 `false`（或提供 `customUpdatePresenter`）。此後更新器不再顯示自己的提示視窗，只負責維護 `state`——若你嵌入了開發版更新元件，它們仍會照常運作——由你透過下列不可分割的方法來顯示、略過與安裝：

| 方法 | 效果 |
| --- | --- |
| `refreshNow() async -> Release?` | 立即檢查 Feed。絕不顯示任何東西。 |
| `installability(for: Release) -> Installability` | 某個 release 能否在此安裝，以及原因。 |
| `dismissUpdate(build: Int)` | 針對這一個組建停止自動顯示。永久保存在 `UserDefaults.standard` 中，依 Channel 與 bundle identifier 分別記錄。 |
| `resetDismissedUpdate()` | 清除上述略過設定。 |
| `installUpdate() async -> Bool` | 啟動下文所述的安裝流程。 |
| `openChannelPage() async -> Bool` | 在 Safari 中開啟 Channel URL。 |

一個附自訂提示的完整無頭設定：

```swift
#if IOSPARKLE_ENABLED
import SwiftUI
import iOSparkle

@MainActor
final class AppFlow: ObservableObject {
    @Published var busy = false  // your flows set this; the prompt below is never offered while it is true
}

@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/my-app-dev")!,
        configuration: .init(presentsAutomaticAlert: false)  // no built-in alert; `state` is all we observe
    )
}

struct UpdatePrompt: View {
    let release: IOSparkleUpdater.Release
    let onLater: () -> Void
    let onUpdate: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Version \(release.version) (\(release.build)) is available")
            if let notes = release.releaseNotes { Text(notes) }
            HStack {
                Button("Later", action: onLater)
                Button("Update", action: onUpdate).buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }
}

struct RootView: View {
    @ObservedObject private var updater = Updates.updater
    @StateObject private var flow = AppFlow()  // however your app owns its flow state
    @State private var offeredBuild: Int?

    var body: some View {
        ContentView()
            .iOSparkleUpdater(updater)
            .onChange(of: updater.state) { _ in offerIfNeeded() }
            .onChange(of: flow.busy) { _ in offerIfNeeded() }
            .sheet(isPresented: Binding(get: { offeredRelease != nil }, set: { if !$0 { offeredBuild = nil } })) {
                if let release = offeredRelease {
                    UpdatePrompt(
                        release: release,
                        onLater: {
                            updater.dismissUpdate(build: release.build)
                            offeredBuild = nil
                        },
                        onUpdate: { Task { await updater.installUpdate() } }
                    )
                }
            }
    }

    // The prompt's own gates: a newer installable build, the app not busy, and this build neither
    // offered already nor dismissed with Later. `isBusy` is not consulted here: with the built-in
    // alert off and no custom presenter, `isBusy` gates nothing.
    private func offerIfNeeded() {
        guard case let .updateAvailable(release, .installable) = updater.state, !flow.busy,
              release.build != offeredBuild, release.build != updater.dismissedBuild else { return }
        offeredBuild = release.build
    }

    private var offeredRelease: IOSparkleUpdater.Release? {
        guard case let .updateAvailable(release, .installable) = updater.state, release.build == offeredBuild
        else { return nil }
        return release
    }
}
#endif
```

`customUpdatePresenter` 是適用於 UIKit 的替代方案，也適合不需要成為視圖階層一部分的提示。它由找到較新且可安裝組建的自動檢查呼叫，且只會在通過與內建提示視窗相同的四道門檻之後才呼叫——不在安裝中、不是測試宿主、該組建未被使用者按 **稍後** 略過，且 `isBusy` 不為 `true`——因此這些門檻會替你套用。`refreshNow()` 絕不會呼叫它。

```swift
@MainActor
enum PromptQueue {
    static var pendingUpdate: IOSparkleUpdater.Release?   // your UI observes this and shows its prompt
}

@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/my-app-dev")!,
        configuration: .init(customUpdatePresenter: { release, _ in
            PromptQueue.pendingUpdate = release   // keep the second argument if your prompt calls installUpdate() or dismissUpdate(build:)
        })
    )
}
```

## 安裝

在下列情況下，`installUpdate()` 會回傳 `false` 且沒有任何副作用：目前沒有可安裝的 release（狀態必須是 `.updateAvailable(_, .installable)` 或 `.upToDate(_, .installable)`）、已經有安裝正在進行，或系統拒絕開啟安裝 URL。最後一種情況發生在使用者於系統對話框中點選 **取消**（Cancel）時，或在模擬器上。此時什麼都沒有改變，可以重試這個呼叫。

系統接受請求後，`installUpdate()` 會：

1. 取消所有進行中的檢查。
2. 向每個開啟中的 scene 取得其 `stateRestorationActivity` 並儲存，讓 App 重新啟動後回到同一個畫面。
3. 執行 `beforeExitForInstall`，時間上限為 `exitHookTimeout`。
4. 呼叫 `exit(0)` 並回傳 `true`。

結束行程是必要的，逾時上限也是。使用者確認後，iOS 會就地替換 App，但會等它離開前景。一個卡住的 hook——例如等待某個 socket 的非同步寫出——會讓行程持續存活，並讓系統的安裝協調程式 `runningboardd` 陷入死結，因為它正在等待 App 結束。因此更新器最多只等待 `exitHookTimeout`（預設 2 秒），時間一到就取消 hook 的任務，並無論如何都結束行程。請讓 hook 保持簡短，並讓它遵守取消要求。

從這裡開始，行程由 iOS 接管：它會在主畫面的圖示上顯示進度，接著重新啟動更新後的 App。交接之後發生的失敗——無法連線到 manifest、裝置不在佈建描述檔中、憑證不受信任——會透過系統提示視窗回報，而不會通知 App。這正是 `iosparkle verify` 應該放進發佈流程的原因：參閱 [CLI 與 App Store Audit](cli-and-audit.md)。

### 撰寫結束前的 hook

有兩種寫法可以穩定通過編譯。只 await main actor 函式的 hook 可以直接內嵌傳入。而 await 其他任何東西的 hook——nonisolated 的非同步函式、actor 方法，甚至是 `Task.yield()`——必須在獨立的陳述式中宣告其設定：

```swift
@MainActor
enum Updates {
    private static let configuration = IOSparkleUpdater.Configuration(
        beforeExitForInstall: { await Log.flush() }        // awaits off the main actor
    )
    static let updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/my-app-dev")!,
        configuration: configuration
    )
}
```

如果把同一個 closure 內嵌寫在 `IOSparkleUpdater(…)` 呼叫中，Swift 6 編譯器會以 `default argument cannot be both main actor-isolated and @concurrent` 拒絕它，這條診斷訊息針對的是初始化方法的預設引數，而不是 closure 本身。獨立宣告可以避開這個問題。
