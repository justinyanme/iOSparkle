# Host App SDK 与无头 API

`iOSparkle` 是单个 SwiftPM 库目标：没有资源，没有第三方依赖，支持 iOS 16 及更高版本。只需一个对象 `IOSparkleUpdater`，它负责拉取 Feed、判断某个构建能否安装、展示更新，并把安装交给 iOS。请在你显式声明的编译条件后面导入它（参见[快速上手](quickstart.md)）。

```swift
#if IOSPARKLE_ENABLED
import iOSparkle
#endif
```

除非另有说明，本章中出现的所有名称都是公开 API。

```swift
@MainActor
public final class IOSparkleUpdater: ObservableObject
```

## 创建更新器

```swift
@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/my-app-dev")!,
        configuration: .init(feedHeaders: ["Authorization": "Bearer <token>"])  // optional
    )
}
```

`channelURL` 是 Channel 目录。如果缺少末尾斜杠会自动补上，规范化后的值通过 `updater.channelURL` 暴露。Feed 始终从 `<channelURL>feed.json` 读取。

`IOSparkleUpdater` 标注了 `@MainActor`，同时是 `ObservableObject`，因此要在 main actor 上创建和使用。在 SwiftUI 中用 `@StateObject` 或 `@ObservedObject` 持有它；在 UIKit 中用 Combine 订阅 `updater.$state`。

## 可观察状态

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

| case | 含义 |
| --- | --- |
| `idle` | 还没有任何一次检查完成。 |
| `checking` | 有一个 Feed 请求正在进行中。 |
| `updateAvailable(release, installability)` | `release.build` 大于本地构建号。 |
| `upToDate(release, installability)` | Feed 中的构建并不更新。release 会被保留，以便重新安装。 |
| `unavailable` | 手动检查失败：没有返回 HTTP `200`、出现网络错误，或者 Feed 格式错误、是为另一个 bundle 编写的、或使用了更新的 schema。 |

自己绘制 UI 时，有两条规则值得了解：

- **自动**检查失败时，会恢复之前的状态，而不是显示 `.unavailable`，因此不稳定的网络连接永远不会抹掉已经发现的更新。
- `schemaVersion` 大于 `1` 的 Feed 也以同样方式被忽略：它并不是格式错误，只是比这个更新器能理解的版本更新而已。

### `Release`

Channel 中 `feed.json` 的一一对应映像：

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

`manifestURL` 始终是绝对的 `https` URL：如果 Feed 提供了 `manifestURL` 就用它，否则使用 Channel 目录下的 `manifest.plist`。

### `Installability`

```swift
public enum Installability: Sendable, Equatable {
    case installable
    case simulatorUnsupported
    case incompatibleOS(minimumVersion: String)
}
```

`installability(for: release)` 可以针对任意 release 给出结果，无论现在还是以后。首先检查是否为模拟器；然后将设备的系统版本与 `release.minimumOSVersion` 逐段比较，缺失的段按零计算（`17` 与 `17.0` 相等）。如果 `minimumOSVersion` 不是用点分隔的数字，例如 `17..0`，该 release 就会被判定为不可安装。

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

| 属性 | 默认值 | 用途 |
| --- | --- | --- |
| `throttleInterval` | `.seconds(30)` | 两次自动检查之间的最短间隔，使用 `ContinuousClock` 计时，因此设备休眠期间也会继续计时。手动检查从不受节流限制。 |
| `requestTimeout` | `4` | Feed 请求的超时时间，单位为秒。超时或设备离线时，检查会静默结束。 |
| `feedHeaders` | `nil` | 添加到每个 `feed.json` 请求中的请求头。每次请求都会重新调用该闭包，因此可以在其中刷新 token。 |
| `presentsAutomaticAlert` | `true` | 设为 `false` 只会关闭内置的自动弹窗（即 `UIAlertController`），不影响其他任何东西。此时更新器只更新 `state`。开发版更新组件（`IOSparkleDebugSection`、`IOSparkleDebugView`、`IOSparkleDebugViewController`）由你自行嵌入，并且照常工作。 |
| `allowsAutomaticChecksInDebugBuilds` | `false` | 设为 `true`，即可在从 Xcode 运行的 `DEBUG` 构建中启用自动检查。 |
| `isBusy` | `nil` | 当应用处于不能被弹窗打断的流程中时返回 `true`。它是四道展示门槛中的最后一道，在自动检查发现更新且可安装的构建时求值。它从不改变 `state`。 |
| `customUpdatePresenter` | `nil` | 替换内置弹窗。通过同样的四道展示门槛后，以 release 和更新器作为参数被调用。优先级高于 `presentsAutomaticAlert`。 |
| `beforeExitForInstall` | `nil` | 在 iOS 接受安装请求之后、进程退出之前运行。在这里落盘保存状态。 |
| `exitHookTimeout` | `.seconds(2)` | `beforeExitForInstall` 最多可以运行多久。参见[安装](#安装)。 |

`feedHeaders` 只用于 Feed 请求。这个请求由 Host App 发出，而 Host App 是整个流程中唯一能够发送请求头的一方；iOS 会自行获取 manifest 和安装包，不附带任何东西。[自托管与私有 Channel](self-hosting.md) 介绍了如何把请求头与短期有效的 manifest 链接结合使用。

`Configuration` 还有第二个初始化方法，其 `feedHeaders` 参数是普通的 `[String: String]`，上面的示例用的就是它。

## 生命周期

```swift
public func startAutomaticChecks()
public func stopAutomaticChecks()

@discardableResult
public func refreshNow() async -> Release?
```

`startAutomaticChecks()` 开始观察 scene 的生命周期事件：

- 每当有 scene 激活时就开始一次检查；如果调用时已经有处于活跃状态的 window scene，则立即检查。
- 当 scene 失去活跃状态或进入后台时，进行中的检查会被取消，并恢复之前的状态。
- 同一时间最多只运行一次检查，自动检查遵守 `throttleInterval`。
- 重复调用不会有副作用。`stopAutomaticChecks()` 会移除观察并取消进行中的自动检查。释放更新器也会产生同样的效果。

在 SwiftUI 中，`.iOSparkleUpdater(updater)` 等同于 `onAppear { updater.startAutomaticChecks() }`。无论使用哪种 UI 框架，都不需要在 scene delegate 中转发任何事件。

`refreshNow()` 会立即检查 Feed，无视节流状态，并且从不展示 UI。它返回找到的 `Release`，若检查失败或被取消则返回 `nil`。发起新的检查会替换掉正在进行中的检查。

## 一次检查做了什么

1. **请求。** 以 `reloadIgnoringLocalAndRemoteCacheData`、`requestTimeout` 以及 `feedHeaders` 发起 `GET <channelURL>feed.json`。它使用一个不带缓存、cookie 存储和凭据存储的临时（ephemeral）`URLSession`，并且只在重定向目标为 `https` 时才跟随重定向。
2. **校验。** 响应必须是 HTTP `200`，Feed 必须能按 schema 版本 `1` 解码，`bundleId` 必须等于 `Bundle.main.bundleIdentifier`，manifest URL 必须是 `https`。Channel URL 本身也必须是 `https`；否则不会发出任何请求。
3. **判定。** `state` 变为 `.updateAvailable` 或 `.upToDate`，并携带 release 及其 `Installability`。
4. **展示**（仅限自动检查，且仅针对更新且可安装的构建）：通过各道门槛后，如果设置了 `customUpdatePresenter` 就调用它，否则在 `presentsAutomaticAlert` 为真时显示内置弹窗。

展示门槛按以下顺序执行，与更新器的 `presentAutomaticUpdate(_:)` 完全一致：应用不在安装过程中（`!isInstalling`）；进程不是测试宿主（`!isRunningTests()`）；该构建不是用户点了 **稍后** 而忽略的那个（`dismissedBuild != release.build`）；以及 `isBusy?() != true`。只有全部通过后，才会在设置了 `customUpdatePresenter` 时调用它，或在 `presentsAutomaticAlert` 为 `true` 时显示内置弹窗。

这些门槛只用于自动展示。`refreshNow()` 和开发版更新组件从不参考它们，也没有任何门槛会改变 `state`。这对无头 UI 有一个重要影响：当 `presentsAutomaticAlert` 设为 `false` 且没有 `customUpdatePresenter` 时，门槛仍会被求值，但无论结果如何都不会展示任何东西，因此 `isBusy` 没有任何可观察的效果——`state` 照样会变成 `.updateAvailable`。无头 UI 要么自行应用忙碌标志（参见[无头模式](#无头模式)），要么使用 `customUpdatePresenter`，让门槛替它生效。

## 运行环境矩阵

更新器会在五种情况下自行调整行为。所有情况下，手动路径——`refreshNow()` 和开发版更新组件——都能照常工作。

| Host App 运行在哪里 | 自动检查与弹窗 | `installability(for:)` |
| --- | --- | --- |
| 真机，从 Channel 安装（`-O` 构建） | 开启：每次 scene 激活时检查，节流 30 秒 | `.installable`；低于 `minimumOSVersion` 时为 `.incompatibleOS` |
| 真机，从 Xcode 运行（`Debug`，定义了 `DEBUG`） | 默认关闭；设置 `allowsAutomaticChecksInDebugBuilds: true` 后开启 | `.installable` |
| iOS 模拟器 | 关闭 | `.simulatorUnsupported` |
| 设备系统版本低于 `minimumOSVersion` | 仍会检查 Feed 以保持 `state` 为最新，但不显示弹窗 | `.incompatibleOS(minimumVersion:)` |
| XCTest 或 UI Test 宿主（由 `XCUIApplication` 启动） | 关闭，并且永远不会自动展示任何东西 | 正常计算 |

`DEBUG` 是编译后库的属性，而不是你应用自身 `#if DEBUG` 代码的属性：只有当 `iOSparkle` 模块在 Xcode 的 `Debug` 配置（`-Onone`）下编译时才会定义它。从 `Release` 复制出来的配置（例如 `DevOTA`）会以 `-O` 且不带 `DEBUG` 的方式编译该库，因此从 Channel 安装的 OTA 构建的行为与第一行相同。

测试宿主通过以下方式识别：进程的 `XCTestConfigurationFilePath`、`XCTestSessionIdentifier` 或 `XCTestBundlePath`，`DYLD_INSERT_LIBRARIES` 中的 `XCT` 库，或者存在 `XCTestCase`、`XCTAutomationSession`、`XCTTargetBootstrap` 这些类。[故障排查](troubleshooting.md)列出了更新器可能保持静默的全部原因。

## 内置 UI

### 自动弹窗

内置展示器会显示一个标题为 **发现新版本**（英文界面为 **Update Available**）的 `UIAlertController`。

- 消息以一行结构化信息开头，例如 `1.4.0 (118) · 79806e2`：依次为版本号、构建号和提交哈希的前七个字符；如果 Feed 提供了下载大小，后面还会附上（由 `ByteCountFormatter` 格式化，因此具体文字随设备而定）。Feed 未提供的部分会被省略。如果 Feed 包含 `releaseNotes`，其后会跟上最多六行、280 个字符的纯文本。
- **稍后**（`UIAlertAction.Style.cancel`）会针对该构建调用 `dismissUpdate(build:)`。**更新**（首选操作）会调用 `installUpdate()`。
- 在显示任何内容之前，更新器会在应用处于 `.foregroundActive` 状态的 window scene 中找到 key window，并遍历其根视图控制器下的整个视图控制器树。只要有任何控制器正在展示或关闭另一个控制器、自身正被展示或关闭、或正处于转场过程中，本次检查就会跳过弹窗。`state` 仍然是 `.updateAvailable`，节流间隔过后的下一次自动检查会再次尝试。

只有在 `isBusy` 和忽略门槛都通过之后才会去查看窗口，因此处于忙碌状态或已忽略该构建的应用永远不会触碰视图层级。

### 开发版更新组件

三个组件覆盖面向开发者的一侧：两个 SwiftUI 视图，以及一个承载其中之一的 UIKit 视图控制器。它们在上述矩阵中的每一种运行环境下都能工作，并且从不启动自动检查。

| 组件 | 显示内容 |
| --- | --- |
| `IOSparkleDebugSection(updater:)` | 用于 `Form` 或 `List` 的 `Section`：一行状态、主操作，以及一个通往详情页的 **开发版更新** 链接。分区标题：**频道更新列表**。 |
| `IOSparkleDebugView(updater:)` | 详情页：同样的状态和操作、**已安装构建**（版本、构建号、bundle ID）、**频道更新列表**（版本、构建号、发布日期、最低 iOS 版本、下载大小、带复制按钮的提交哈希）、**打开频道页面**、已忽略的构建，以及 **重置已忽略更新**。 |
| `IOSparkleDebugViewController(updater:)` | 承载 `IOSparkleDebugView` 的 UIKit 视图控制器。把它 push 到 `UINavigationController` 上即可。 |

主操作会随状态变化：尚未加载或不可用时为 **立即检查**；存在更新且可安装的构建时为 **更新**；当前构建与 Feed 一致时为 **重新安装**；在模拟器或系统版本不兼容时为一行显示原因的禁用状态；检查过程中则显示进度指示器。这些组件出现时会刷新 Feed，并绕过自动检查的节流。

**打开频道页面** 会调用 `openChannelPage()`，在 Safari 中打开 Channel URL。

### 预览

`IOSparkleUpdater.preview(state:)` 会构造一个状态被预设并冻结的更新器。它从不访问网络、从不启动检查，并忽略忽略记录的持久化，因此可以放心用于 SwiftUI 预览和单元测试。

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

它的完整签名：

```swift
public static func preview(
    state: State,
    channelURL: URL = URL(string: "https://ota.example.com/app-dev/")!,
    localVersion: String = "1.0.0",
    localBuild: Int = 100,
    dismissedBuild: Int? = nil
) -> IOSparkleUpdater
```

### 本地化

每一条内置字符串都提供英文、简体中文和繁体中文版本，以普通 Swift 代码的形式编译进库中。语言取 `Bundle.main.preferredLocalizations` 中的第一个匹配项，其次是 `Locale.preferredLanguages`，都不匹配时回退到英文。单独的 `zh` 解析为简体中文；`zh-TW`、`zh-HK` 和 `zh-MO` 解析为繁体中文。

## 无头模式

如果要绘制自己的 UI，请将 `presentsAutomaticAlert` 设为 `false`（或提供 `customUpdatePresenter`）。此后更新器不再显示自己的弹窗，只维护 `state`——如果你嵌入了开发版更新组件，它们仍会照常工作——由你通过以下原子方法来展示、忽略和安装：

| 方法 | 作用 |
| --- | --- |
| `refreshNow() async -> Release?` | 立即检查 Feed。从不展示任何东西。 |
| `installability(for: Release) -> Installability` | 某个 release 能否在此处安装，以及原因。 |
| `dismissUpdate(build: Int)` | 针对这一个构建抑制自动展示。持久化保存在 `UserDefaults.standard` 中，按 Channel 和 bundle identifier 分别记录。 |
| `resetDismissedUpdate()` | 清除该抑制。 |
| `installUpdate() async -> Bool` | 启动下文所述的安装流程。 |
| `openChannelPage() async -> Bool` | 在 Safari 中打开 Channel URL。 |

一个带自定义提示的完整无头配置：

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

`customUpdatePresenter` 是适用于 UIKit 的替代方案，也适用于不需要成为视图层级一部分的提示。它由发现了更新且可安装构建的自动检查调用，并且只在通过与内置弹窗相同的四道门槛之后才调用——不在安装中、不是测试宿主、该构建未被用户点 **稍后** 忽略、且 `isBusy` 不为 `true`——因此这些门槛会替你应用。`refreshNow()` 从不调用它。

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

## 安装

在以下情况下，`installUpdate()` 会返回 `false` 且不产生任何副作用：当前没有可安装的 release（状态必须是 `.updateAvailable(_, .installable)` 或 `.upToDate(_, .installable)`）、已经有安装正在进行，或者系统拒绝打开安装 URL。最后一种情况发生在用户于系统对话框中点击 **取消**（Cancel）时，或在模拟器上。此时什么都没有改变，可以重试该调用。

当系统接受请求后，`installUpdate()` 会：

1. 取消所有进行中的检查。
2. 向每个打开的 scene 索取其 `stateRestorationActivity` 并保存，使应用在重新启动后回到同一个界面。
3. 运行 `beforeExitForInstall`，时长受 `exitHookTimeout` 限制。
4. 调用 `exit(0)` 并返回 `true`。

退出是强制的，超时同样是强制的。用户确认后，iOS 会原地替换应用，但要等它离开前台。一个挂起的 hook——比如等待某个 socket 的异步刷写——会让进程一直存活，并使系统的安装协调进程 `runningboardd` 陷入死锁，因为它正在等待应用终止。因此更新器最多等待 `exitHookTimeout`（默认 2 秒），到期时取消 hook 所在的任务，然后无论如何都会退出。请让 hook 尽量简短，并让它响应取消。

此后进程由 iOS 接管：它在主屏幕图标上显示进度，然后重新启动更新后的应用。交接之后发生的失败——manifest 无法访问、设备不在描述文件中、证书不受信任——会通过系统弹窗报告，而不会通知应用。这正是 `iosparkle verify` 应当放进发布流水线的原因：参见 [CLI 与 App Store Audit](cli-and-audit.md)。

### 编写退出 hook

有两种写法可以可靠地通过编译。只 await main actor 函数的 hook 可以内联传入。而 await 其他任何东西的 hook——nonisolated 的异步函数、actor 方法，甚至 `Task.yield()`——必须在单独的语句中声明其配置：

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

如果把同一个闭包内联写在 `IOSparkleUpdater(…)` 调用里，Swift 6 编译器会以 `default argument cannot be both main actor-isolated and @concurrent` 拒绝它，这条诊断针对的是初始化方法的默认参数，而不是闭包本身。单独声明可以避开这个问题。
