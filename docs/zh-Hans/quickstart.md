# 快速上手

iOSparkle 为 iOS 或 iPadOS App 的开发构建提供无线（OTA）自更新能力。这个库永远不会进入 App Store 构建：只有开发变体会链接它，每一处使用都包裹在显式的编译条件之内，而 **App Store Audit**（上架合规审计）会证明待发布的归档中没有任何残留。

整个接入流程只有五步：

1. [选择隔离模式](#1-选择隔离模式)
2. [用 `#if IOSPARKLE_ENABLED` 包裹每一处使用](#2-红线if-iosparkle_enabled)
3. [接入三行代码](#3-接入代码)
4. [将第一个构建发布到 Channel（更新频道）](#4-发布第一个构建)
5. [运行 App Store Audit](#5-运行-app-store-audit必做)

## 准备工作

- Xcode 16 或更高版本。该包使用 `swift-tools-version: 6.0`，支持 iOS 16.0 及更高版本。
- 一个 Apple Developer 团队，以及一台可以从 Xcode 运行 App 的设备。OTA 安装需要列出该设备的 Development 或 Ad Hoc 描述文件，因此你发布的构建不能使用 App Store 签名。
- 一个能通过 HTTPS 提供四个静态文件的位置。任何静态托管服务都可以；参见[自托管与私有 Channel](self-hosting.md)。
- `iosparkle` 命令行工具（macOS 13 或更高版本）。从[最新的 GitHub Release](https://github.com/justinyanme/iOSparkle/releases/latest) 下载已签名、已公证的通用二进制文件，并校验其校验和：

  ```sh
  curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/iosparkle-macos-universal.tar.gz
  curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/SHA256SUMS
  shasum -a 256 --check SHA256SUMS
  tar -xzf iosparkle-macos-universal.tar.gz
  ```

  将 `iosparkle` 移到你的 `PATH` 中（例如 `mkdir -p "$HOME/.local/bin" && mv iosparkle "$HOME/.local/bin/"`），或者在源码检出目录中用 `swift build -c release --package-path cli` 自行构建（参见 [CLI 与 App Store Audit](cli-and-audit.md#安装)）。

本章中，待发布的 App 是 `MyApp`（`com.example.myapp`），开发版 App 是 `MyAppDev`（`com.example.myapp.dev`），Channel 位于 `https://ota.example.com/my-app-dev/`。

## 1. 选择隔离模式

两种模式都能让 iOSparkle 完全远离 `MyApp`。任选其一。

### 双 Target 隔离（推荐）

两个 App 目标共享同一套源码。只有开发目标声明 `iOSparkle` 包依赖。

| | `MyApp`（发布到 App Store） | `MyAppDev`（接收 OTA 更新） |
| --- | --- | --- |
| 源码 | 共享 | 共享 |
| Bundle ID | `com.example.myapp` | `com.example.myapp.dev` |
| `iOSparkle` 包依赖 | 无 | 已链接 |
| `SWIFT_ACTIVE_COMPILATION_CONDITIONS`（Debug 和 Release） | *（保持不变）* | `$(inherited) IOSPARKLE_ENABLED` |

在 Xcode 中这样设置：

1. 选中 `MyApp` 目标，选择 **Edit ▸ Duplicate**，然后选择 **Duplicate Only**。将副本重命名为 `MyAppDev`，并把它的 Bundle ID 改为 `com.example.myapp.dev`。
2. 选择 **File ▸ Add Package Dependencies…**，添加 `iOSparkle` 包（`https://github.com/justinyanme/iOSparkle.git`），并在 **Add to Target** 中只选择 `MyAppDev`。
3. 在 `MyAppDev` 的构建设置中，为 `Debug` 和 `Release` **两者**都将 **Swift Active Compilation Conditions** 设为 `$(inherited) IOSPARKLE_ENABLED`。`MyApp` 保持不动。

`MyAppDev` 是一个普通的 App 目标：给它单独的图标和显示名称，这样两个 App 在设备上一眼就能区分开。

### 单 Target 多配置

如果无法添加第二个目标，就保留一个目标，并为 OTA 构建添加一个配置。

1. 在项目编辑器中选中项目，然后打开 **Info ▸ Configurations**。复制 `Release` 并将副本命名为 `DevOTA`。它会从 `Release` 继承 `-O`。
2. 为该目标添加 `iOSparkle` 包依赖。
3. 在该目标上设置以下构建设置：

| 设置 | `Debug` | `DevOTA` | `Release` |
| --- | --- | --- | --- |
| `SWIFT_ACTIVE_COMPILATION_CONDITIONS` | `$(inherited) DEBUG IOSPARKLE_ENABLED` | `IOSPARKLE_ENABLED` | *（不得包含 `IOSPARKLE_ENABLED`）* |
| `PRODUCT_BUNDLE_IDENTIFIER` | `com.example.myapp.dev` | `com.example.myapp.dev` | `com.example.myapp` |
| `EXCLUDED_SOURCE_FILE_NAMES` | 无 | 无 | `iOSparkle.o` |

用 Xcode 的条件写法表示：

```text
SWIFT_ACTIVE_COMPILATION_CONDITIONS[config=Debug]   = $(inherited) DEBUG IOSPARKLE_ENABLED
SWIFT_ACTIVE_COMPILATION_CONDITIONS[config=DevOTA]  = IOSPARKLE_ENABLED
PRODUCT_BUNDLE_IDENTIFIER[config=Debug]             = com.example.myapp.dev
PRODUCT_BUNDLE_IDENTIFIER[config=DevOTA]            = com.example.myapp.dev
EXCLUDED_SOURCE_FILE_NAMES[config=Release]          = iOSparkle.o
```

`Debug` 同样会链接 iOSparkle，因此它也要使用 `.dev` 标识符：如果使用 App Store 的标识符，它拉取的 Feed（发布清单）中的 `bundleId` 将永远无法匹配，而且在设备上还会与 App Store 构建冲突。

`Release` 仍然能看到这个包依赖，所以 `iOSparkle` 模块会被编译；但整个库是一个 SwiftPM 目标，Xcode 会把它编译成单个目标文件 `iOSparkle.o`。在 `Release` 中排除这一个文件后，就没有任何东西需要链接或嵌入。[第 5 步](#5-运行-app-store-audit必做)中的 App Store Audit 会在每次归档时验证这一点。

### 为什么要使用独立的 `.dev` Bundle ID

如果设备上已安装的 App 与 OTA 包的 Bundle ID 相同，iOS 会拒绝覆盖安装，除非已安装的 App 本身也是通过描述文件安装的。App Store 或 TestFlight 构建并不是，因此如果共用同一个标识符：

- 已安装 App Store 构建的测试人员必须先删除它（丢失所有本地数据），才能安装 OTA 构建。
- App Store 构建和 OTA 构建永远无法在同一台设备上共存。

使用 `com.example.myapp.dev` 后，两个 App 可以并存，每次 OTA 更新都会原地替换上一个 OTA 构建，并保留 App 容器。所有链接 iOSparkle 的配置都应使用 `.dev` 标识符。

## 2. 红线：`#if IOSPARKLE_ENABLED`

每一条 `import iOSparkle`，以及对其类型的每一处使用，都必须放在显式条件之内：

```swift
#if IOSPARKLE_ENABLED
import iOSparkle
#endif
```

这个条件必须由你自己定义，并且只在开发变体中定义：可以是 `IOSPARKLE_ENABLED`，也可以是你的项目中已有的开发标志。

**切勿只用 `#if canImport(iOSparkle)` 来包裹 iOSparkle。** Xcode 会把构建产物目录加入所有共享该目录的目标的模块搜索路径。只要构建过一次 `MyAppDev`，`iOSparkle.swiftmodule` 就会留在那里，于是并不链接 `iOSparkle.o` 的 `MyApp` 会把 `canImport(iOSparkle)` 求值为 `true`：

- 在 `Debug` 中，`MyApp` 会因 `Undefined symbols` 而链接失败。
- 在 `Release`（`-O`，全模块优化）中，编译器会读取那个过期模块的序列化 SIL，并跨模块边界内联 iOSparkle 的代码，包括 `itms-services://?action=download-manifest&url=` 字面量，直接写进待发布的二进制文件。取决于被包裹的代码涉及哪些内容，你会遇到链接错误；更糟的情况是，构建以 `0` 退出、没有任何警告，却带着只有 App Store Audit 才能发现的 App Store 残留被发布出去。

显式条件不会以这种方式失灵：它只由开发变体自身的构建设置定义。

## 3. 接入代码

三行代码就能完成工作。`IOSparkleUpdater` 是 `@MainActor` 隔离的，因此要在主 actor 类型中创建它：SwiftUI 的 `App` 或 `View`、`UIResponder` 的子类（例如场景代理），或者你自己标记为 `@MainActor` 的类型。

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

`.iOSparkleUpdater(_:)` 会在视图出现时调用 `startAutomaticChecks()`；此后更新器会自行监听场景激活。`IOSparkleDebugSection` 是一个用于 `Form` 或 `List` 的 `Section`，并通过 `NavigationStack` 推入它的详情页面。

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

这样一来，运行 `MyAppDev` Release 构建的设备每次回到前台时都会检查 Channel（最多每 30 秒一次），在有更新的构建时显示系统提示框，并在用户轻点 **更新** 后安装。**开发版更新**（Developer Updates）页面会显示已安装的构建和已发布的构建，并提供 **立即检查**、**更新** 和 **重新安装**。

要在从 Xcode 运行的设备上看到实际效果，请打开 **开发版更新** 并轻点 **立即检查**。Debug 构建会刻意关闭自动提示；[故障排查](troubleshooting.md)解释了更新器有意保持静默的每一种情况。

[Host App SDK 与无头 API](client-sdk.md) 一章介绍了配置（私有 Channel 的请求头、忙碌标志、退出钩子），以及如何用 Host App（宿主 App）自己的 UI 替换内置提示框。

## 4. 发布第一个构建

发布的构建应当是用 **Release** 配置（单 Target 方案中为 `DevOTA`）从 `MyAppDev` 归档得到的。从 Channel 安装的 `-O` 构建正是更新器视为正式环境的变体：自动检查处于开启状态。

1. 先预留构建编号，再用它进行构建。

   ```sh
   CHANNEL=https://ota.example.com/my-app-dev
   BUILD=$(iosparkle next-build --channel-url "$CHANNEL")     # 1 for a new Channel
   ```

   ```sh
   xcodebuild -project MyApp.xcodeproj -scheme MyAppDev -configuration Release \
     -derivedDataPath build/DerivedData -archivePath build/MyAppDev.xcarchive \
     archive CURRENT_PROJECT_VERSION="$BUILD"
   ```

2. 导出一个用于开发的已签名 IPA。`ExportOptions.plist`：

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

   如需 Ad Hoc 导出，请将 method 设为 `release-testing`。App Store 导出不包含设备列表，无法无线安装；`iosparkle publish` 会拒绝它。

3. 发布。所有内容都在你的 Mac 上生成；目标位置只负责存储文件。

   ```sh
   iosparkle publish --ipa build/MyAppDev/MyAppDev.ipa --channel-url "$CHANNEL" \
     --out ./channel --commit "$GIT_COMMIT" --notes-file notes.txt
   ```

   将 `./channel` 上传到 Channel 所在位置，或者用 `--ssh deploy@ota.example.com:/var/www/ota/my-app-dev` 代替 `--out`，让 `publish` 通过 SSH 完成上传。

4. 端到端验证。

   ```sh
   iosparkle verify --channel-url "$CHANNEL" --ipa build/MyAppDev/MyAppDev.ipa
   ```

5. 在设备上用 Safari 打开 `https://ota.example.com/my-app-dev/` 并轻点 **Install**，完成一次性安装。之后的每次更新都会通过 App 本身送达。

Channel 目录、Feed 文件和安装清单的规范见[静态 Feed 与 Channel 规范](channel-and-feed-spec.md)；所有命令和参数见 [CLI 与 App Store Audit](cli-and-audit.md)。

## 5. 运行 App Store Audit（必做）

只有当待发布的归档通过 App Store Audit 时，接入才算完成。在同一个 `DerivedData` 中先归档 `MyAppDev`，再归档 `MyApp`，并让两个归档共享同一个产物目录。Xcode 通常会为每个归档分配独立的产物目录，这会把 `MyAppDev` 留下的 `iOSparkle.swiftmodule` 隐藏起来；使用共享目录后，`MyApp` 就紧挨着它编译——这正是单独使用 `canImport` 会失灵的情形——而审计依然针对真实的归档运行，即经过剥离并带有 dSYM 的归档。这与本仓库自身 CI 运行的关卡完全相同。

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

在审计任何内容之前，两个归档都必须以 `0` 退出：链接步骤失败会留下一个不完整的 `.app`，对这个残留物的审计会因错误的原因而通过。`CODE_SIGNING_ALLOWED=NO` 会跳过签名，审计并不需要签名。`DWARF_DSYM_FOLDER_PATH` 这一行让每个归档的 dSYM 留在 Xcode 收集它们的位置，因此请审计 `.xcarchive` 而不是导出的 `.ipa`，这样符号检查也会运行。在单 Target 方案中，先用 `archive MyApp DevOTA` 归档这唯一的 scheme。

为了确认审计不是“睁眼瞎”，也请对开发归档运行一次：`iosparkle audit-appstore build/MyAppDev-Release.xcarchive` 必须**失败**。

每次修改目标、配置或包依赖后，都要重新通过这道关卡。[CLI 与 App Store Audit](cli-and-audit.md) 一章介绍了五项检查，面向编程智能体的现成工作流见 [`skills/iosparkle-integrate`](../../skills/iosparkle-integrate/SKILL.md)。
