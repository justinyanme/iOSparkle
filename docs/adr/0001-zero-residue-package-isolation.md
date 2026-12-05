---
status: accepted
---

# 0001. 客户端单目标零资源包结构与双轨零残留隔离契约

为确保 **Host App** 的 App Store 上架产物 100% 不残留任何 `iOSparkle` 符号、类型元数据或 `itms-services://` 字符串，同时允许真机开发构建运行在 `-O` Release 编译优化级别下，我们锁死以下客户端打包与接入契约：

1. **根 `Package.swift` 四大结构不变量**：最低工具链定为 `swift-tools-version: 6.0`（`platforms: [.iOS(.v16)]`），仅导出单一 Library Product `iOSparkle`（对应唯一 Target `iOSparkle`），永久保持**零内部子 Target、零 Bundle 资源声明（不使用 `resources:` 或 `.xcstrings`，UI 与文案纯代码 + 系统 SF Symbols 内联实现）、零第三方包依赖、零内嵌可执行文件**。配套 `iosparkle` 命令行工具若采用 Swift 实现，必须置于独立子目录（如 `cli/Package.swift`），绝不向根 `Package.swift` 引入共享子模块或外部依赖。
2. **两级官方接入模型**：
   - **一等推荐（双 Target 变体隔离）**：正式版 Target 完全不声明 `iOSparkle` 依赖；开发版 Target 使用独立 `.dev` Bundle ID（避开 iOS 系统禁止用带描述文件的 OTA 包原地覆盖无描述文件商店包的硬限制，并与正式版同机并存）、链接 `iOSparkle`，且在 `Debug` 与 `Release`（`-O`）下均开启显式开发编译宏。
   - **存量兼容（单 Target 多 Configuration 排除链接）**：新建继承自 `-O` 优化的开发配置（如 `DevOTA`，推荐同步将该配置的 `PRODUCT_BUNDLE_IDENTIFIER` 覆盖为 `.dev` 后缀），在上架配置设置 `EXCLUDED_SOURCE_FILE_NAMES[config=Release] = iOSparkle.o`，并强制执行归档级 **App Store Audit**。
3. **显式编译宏门控红线（禁用裸 `#if canImport(iOSparkle)`）**：所有 `import iOSparkle` 与调用点必须置于 **Host App** 显式声明的 `SWIFT_ACTIVE_COMPILATION_CONDITIONS` 宏（官方文档与 Agent 模板统一约定为 `#if IOSPARKLE_ENABLED`，兼容宿主既有开发变体宏）内，**严禁单独使用 `#if canImport(iOSparkle)`**。
4. **五重产物级 App Store Audit 标准**：针对 `.xcarchive`（优先）或 `.ipa` 依次验证：① `.app` 目录树零 `*iOSparkle*` 框架或资源包；② 所有 `Info.plist` 的 `LSApplicationQueriesSchemes` 与 `CFBundleURLTypes` 零 `itms-services` 声明；③ `.app` 内全部 Mach-O 二进制原始字节流中 `itms-services`、`download-manifest`、`iOSparkle` 及公开核心类型名出现次数严格为 `0`；④ `.xcarchive/dSYMs` 反修饰符号表中 `iOSparkle.` 命名空间符号数严格为 `0`；⑤ 描述文件类型防呆校验（拦截误将含 `ProvisionedDevices` 或 `get-task-allow` 的开发包当作商店包审计）。

## Considered Options

- **单独使用 `#if canImport(iOSparkle)` 门控双 Target 共享源码（已否决）**：实测在共享 `DerivedData` 下先构建开发 Target 再构建未链接依赖的正式 Target 时，`-I $(BUILT_PRODUCTS_DIR)` 会读取残留的 `iOSparkle.swiftmodule` 使 `canImport` 误判为 `true`；在 `Debug` 下触发链接失败，而在 `Release`（`-O` WMO）下编译器会从序列化 SIL 中将 `itms-services://...` 静默跨模块内联进正式版二进制并以退出码 `0` 无警告通过。
- **SwiftPM Package Traits（SE-0450）（已否决）**：SE-0450 对包依赖执行全图求并集（Trait Unification），且 Xcode（26.4+）、XcodeGen 与 Tuist 仅在工程级包引用对象上存储 `traits`，无法在单工程内按 Target 或按 Build Configuration 切换。
- **单模块链接 + 链接器 `-Wl,-dead_strip`（已否决）**：Xcode 将 SwiftPM 目标编译为单文件 `iOSparkle.o` 写入 `LinkFileList`，且 Swift 编译器 IRGen（`markGlobalAsUsedBasedOnLinkage`）默认将库内所有 `public` 符号加入 `@llvm.used`（`N_NO_DEAD_STRIP`），导致从未调用的类型描述符与 `itms-services://` 字符串 100% 残留。
- **双 Product 桩模块（`iOSparkle` + `iOSparkleStub`）配合 `-module-alias`（已否决）**：虽可消除 `itms-services://` 字符串，但 `iOSparkleStub.o` 自身的 `public` 符号与类元数据仍会残留于正式二进制与 `.dSYM` 中，违反零符号审计标准。

## Consequences

- `iOSparkle` 客户端全量源码必须收敛在单一 `Sources/iOSparkle/` 目录内，内置 UI 的图标与本地化词条全部通过纯 Swift 代码内联维护。
- 单独对 `strip` 后的 `.ipa` 主二进制执行 `nm` 会产生 0 符号假阴性，因此配套 CLI 的 **App Store Audit** 必须以全 Mach-O 原始字节扫描结合 `.xcarchive` 的 `.dSYM` 符号检查作为权威判据。
