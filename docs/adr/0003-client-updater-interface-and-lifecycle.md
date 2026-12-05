---
status: accepted
---

# 0003. 客户端 `IOSparkleUpdater` 深模块公开接口、自动生命周期挂载与防死锁契约

为实现“3 行代码开箱即用、零 `SceneDelegate` 转发样板、多平台工程与原版 macOS Sparkle 零命名冲突、且绝不干扰本地断点与自动化测试”的客户端体验，我们锁死以下接口与运行时契约：

1. **品牌前缀与单入口深模块命名空间**：模块导入为 `import iOSparkle`；所有公开类型统一采用首字母大写的 **`IOSparkle*`** 前缀（核心协调器 `@MainActor public final class IOSparkleUpdater: ObservableObject` 及嵌套类型 `Configuration`、`State`、`Release`，内置调试组件 `IOSparkleDebugSection` / `IOSparkleDebugViewController`），SwiftUI 视图修饰器采用首字母小写的 **`.iOSparkleUpdater(_:)`**。既符合 Swift 类型首字母大写规范与语法高亮规则，避免与原版 macOS `Sparkle` 重名，又使 **App Store Audit** 可用大小写不敏感的 `iosparkle` 无误报覆盖模块与全部公开类名。
2. **极简配置与 2 秒退出钩子防死锁保护**：默认仅需 `IOSparkleUpdater(channelURL:)` 即可运行；`Configuration` 提供 `throttleInterval`（默认 `30s`，基于含休眠时间的 `ContinuousClock`）、`requestTimeout`（默认 `4s`，`ephemeral` 无缓存会话且错误静默吞掉）、`feedHeaders`（阶段 1 `feed.json` 静态或异步请求头注入）、`isBusy`（仅声明宿主纯业务忙碌断言）以及 `beforeExitForInstall` + `exitHookTimeout`（默认 **`2s`** 硬超时——防止用户点击系统安装确认后宿主异步日志刷盘挂起，导致进程不调 `exit(0)` 而死锁系统 `runningboardd` 覆盖安装）。底层时钟、网络、退出等测试替身保持 `internal` 封装，对宿主仅额外提供 `IOSparkleUpdater.preview(state:)` 供界面预览。
3. **`ObservableObject` 状态观察与双栈自动生命周期内聚**：采用兼容 **iOS 16+** 的 `ObservableObject`（`@Published public private(set) var state`）替代 iOS 17+ 专属的 `@Observable`。SwiftUI 通过 `.iOSparkleUpdater(updater)`、UIKit 通过 `updater.startAutomaticChecks()` 一行挂载；框架内部直接监听 `UIScene` 激活/失活/入后台通知管理节流请求与取消，并在弹窗前自动定位 `.foregroundActive` 窗口场景的主窗口、递归遍历整棵 `rootViewController.children` 控制器树确认无任何模态弹窗或转场动画。
4. **五种运行环境的精确默认行为**：
   - **真机已安装 `-O` Dev OTA 包**：自动回前台检查开启，满足 `bundleId` 匹配、`feed.build > localBuild`、未被 `Later` 抑制且系统满足 `minimumOSVersion` 时弹出更新提示；
   - **Xcode 本地 `DEBUG` 真机运行**：默认跳过自动回前台弹窗（免打断断点调试，可通过 `allowsAutomaticChecksInDebugBuilds` 覆盖），手动开发者面板照常拉取并支持一键安装切回线上 `-O` 包；
   - **iOS 模拟器**：自动检查关闭；手动面板照常拉取展示远端 **Feed** 元数据，但禁用安装动作并标注模拟器不支持无线安装；
   - **系统低于 `feed.minimumOSVersion`**：自动检查静默抑制，手动面板禁用安装并展示所需最低系统版本；
   - **XCTest / UI Test 宿主进程**：自动识别测试环境并静默跳过自动网络检查与弹窗，确保零污染宿主测试稳定性。
5. **无头原子 API 与开箱即用内置 UI 双层解耦**：
   - **原子 API 层（支持 100% 关闭内置 UI 自行实现界面）**：`Configuration` 提供 `presentsAutomaticAlert: Bool = true`（设为 `false` 时框架仅更新状态绝不触碰任何视图层级）与 `customUpdatePresenter` 闭包钩子；`IOSparkleUpdater` 公开暴露完整的无 UI 原子能力——`@Published state`、`installability(for:)`、`refreshNow() async -> Release?`、`dismissUpdate(build:)`、`resetDismissedUpdate()`、`installUpdate() async -> Bool`（取消返回 `false` 零副作用；确认返回 `true` 则写回 `stateRestorationActivity` → 限时执行 `beforeExitForInstall` → `exit(0)`）与 `openChannelPage() async -> Bool`。
   - **默认内置 UI 层（纯代码零资源 Bundle）**：自动提示默认采用系统原生 `UIAlertController`（首行结构化元数据 `版本 (构建) · 短SHA · 体积`，次段可选精简纯文本 `releaseNotes`）；内嵌设置组件 `IOSparkleDebugSection` 采用原生三行 `insetGrouped` 直铺布局，独立二级页 `IOSparkleDebugViewController` / `IOSparkleDebugView` 提供完整本地/远端诊断与重置免打扰记录；纯代码字典内联覆盖 `en` / `zh-Hans` / `zh-Hant`（优先读取 `Bundle.main.preferredLocalizations` 跟随宿主应用语言）。

## Considered Options

- **直接使用 `SparkleUpdater` 命名（已否决）**：易与原版 macOS `Sparkle` 产生品牌混淆，且在同时集成 macOS `Sparkle` 与 iOS `iOSparkle` 的跨平台 Apple 工程中语义容易串台。
- **使用小写首字母类型名 `class iOSparkleUpdater`（已否决）**：违反 Swift API Design Guidelines 与 SwiftLint `type_name` 规则，且在 Xcode / GitHub 语法高亮中会被误渲染为普通标识符而非类型。
- **使用 Swift Observation `@Observable` 宏（已否决）**：`@Observable` 最低要求 iOS 17.0，与 ADR 0001 锁定的 iOS 16.0 基线冲突。
- **向宿主公开暴露完整底层 `Environment` 替身结构体（已否决）**：11 个底层系统闭包会严重放大公开接口表面积（浅模块化）；内置 XCTest 自动静默与 `.preview(state:)` 已满足宿主测试与预览诉求。
