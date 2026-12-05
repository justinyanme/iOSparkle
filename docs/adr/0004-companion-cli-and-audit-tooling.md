---
status: accepted
---

# 0004. 配套 `iosparkle` 纯 Swift 零依赖 CLI、本地构建生成与远端零依赖同步契约

为配合客户端 SDK 让开发者与 CI 用最低门槛完成静态 **Channel** 发布与 **App Store Audit** 合规校验，同时严守 ADR 0001 根 `Package.swift` 零子模块、零外部依赖的边界，我们锁死以下工具链契约：

1. **独立子目录纯 Swift 零依赖包（`cli/Package.swift`）与双轨分发**：
   - 置于独立 `cli/Package.swift`，全部依托 macOS 原生系统能力实现（`PropertyListSerialization` 解析二进制 `Info.plist`、`security cms` 解析 `embedded.mobileprovision`、`CryptoKit` 计算 SHA-256、`CoreImage` `CIQRCodeGenerator` 生成内联 `<svg>` 二维码、`xcrun nm` + `swift-demangle` 检查 `.dSYM`），**0 第三方依赖**；通过共享 `feed.json` v1 黄金测试夹具同时覆盖客户端与 CLI 单测，确保协议字段零漂移。
   - 私有期与源码接入支持 `swift run --package-path cli iosparkle`；仓库转 Public 后，每次 GitHub Release 附带经 **`Developer ID Application` 签名并通过 `xcrun notarytool` 公证**的 `iosparkle-macos-universal.tar.gz`（`arm64` + `x86_64` + `SHA256SUMS`）。
2. **构建机本地生成 + 远端零依赖原子同步**：所有 `.ipa` 解包校验与四文件渲染均在 macOS 构建机本地执行，远端服务器退化为无需安装 Python、`plutil` 或任何自定义脚本的纯静态目录。`publish` 同时支持 `--out <dir>`（本地原子目录生成，供 `tailscale serve`、S3/R2、`rsync` 等上传）与可选 `--ssh <user@host:/remote/dir>`（通过标准 POSIX `ssh` 上传至远端同分区临时目录、硬链接保留上一版 `app-<prev>.ipa` 并执行 `mv` 原子切换，彻底消除远端脚本版本漂移）。
3. **四大核心子命令与 Fail-Closed 防呆契约**（全员支持 `--json` 结构化输出，异常一律非零退出）：
   - `iosparkle next-build --channel-url <url> [--header ...]`：无缓存读取远端 `feed.json`；`200` 输出 `build + 1`；`404` 输出 `1`；任何网络超时、`401/403`、`5xx` 或格式非法严格非零退出，防止构建号误回退。
   - `iosparkle publish --ipa <path> --channel-url <url> (--out <dir> | --ssh <dest>) [--commit <sha>] [--notes <text>|--notes-file <path>] [--keep-builds 2] [--force]`：拦截无设备授权的 App Store Distribution 签名包；若目标目录已有 `feed.json`，强制校验 `bundleId` 一致且 `build > existing.build`（除非传 `--force`）；原子生成 `app-<build>.ipa`（默认保留最近 2 版）、`manifest.plist`、`feed.json` 与含内联 SVG 二维码及深浅色适配的 `index.html`。
   - `iosparkle verify --channel-url <url> [--ipa <local.ipa>] [--header ...]`：端到端核验远端 `feed.json` 与 `manifest.plist` 一致性，并使用 `Range` / 流式 `GET`（不发裸 `HEAD`，规避 S3/R2 预签名链接对 `HEAD` 报 `403`）校验 `.ipa` 可达性、长度与 SHA-256。
   - `iosparkle audit-appstore <archive-or-ipa-path>`：执行五重 **App Store Audit**（Bundle 目录树、`Info.plist` 协议白名单、全 Mach-O 原始字节大小写不敏感扫描 `iosparkle`/`itms-services`/`download-manifest`、`.xcarchive/dSYMs` 反修饰符号检查、以及拦截误传开发签名包的描述文件防呆检查）。

## Considered Options

- **Python / Bash 混合脚本方案（已否决）**：在不同 macOS / CI 环境中易遭遇 `/usr/bin/python3` CLT 弹窗桩或第三方二维码依赖安装痛点，且无法直接复用 Swift 强类型 `Codable` 与原生 `CoreImage` / `CryptoKit`。
- **在远端静态主机驻留发布脚本（已否决）**：迫使远端 Linux / NAS 主机安装额外解析工具并产生本地/远端脚本版本漂移；在 macOS 构建机完成全部静态产物渲染更干净可靠。
