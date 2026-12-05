---
status: accepted
---

# 0002. 静态 Feed v1 协议（`feed.json`）、RFC 3986 双重编码与私有 Channel 分级托管契约

为保证任何开发者的编码 Agent 仅凭文档即可在任意静态托管环境实现服务端发布，同时规避 iOS 系统守护进程 `itunesstored` / `appstored` 的跨进程隔离与云存储预签名过期陷阱，我们锁死以下 **Channel** 与 **Feed** 协议契约：

1. **`Channel` 标准布局与不可变 `.ipa` 命名**：客户端默认接收单一 `channelURL`（自动补齐末尾 `/`），纯静态 **Channel** 目录由 `feed.json`、`manifest.plist`、`app-<build>.ipa` 与首次扫码安装页 `index.html` 组成。官方参考实现默认输出带构建号的 `app-<build>.ipa`（保留最近 2 个版本并清理旧包）以消除 `Range` 断点续传期间发版原地覆盖造成的分片撕裂并支持 CDN 强缓存，同时协议层兼容 `manifest.plist` 内指向任意合法 `https://` `.ipa` 地址。
2. **`feed.json` v1 Schema 与正整数构建号比较语义**：
   - **必填字段（4 项）**：`schemaVersion`（固定整型 `1`；客户端遇 `> 1` 静默忽略，同版本未知字段自动忽略）、`bundleId`（强校验等于 `Bundle.main.bundleIdentifier`）、`version`（非空展示版本串 `CFBundleShortVersionString`）、`build`（严格正整数 `CFBundleVersion >= 1`，作为判断 `feed.build > localBuild` 的唯一机器比较基准）。
   - **可选字段（7 项）**：`manifestURL`（完整 `https://` 地址；省略时默认解析为同目录 `./manifest.plist`）、`publishedAt`（ISO 8601 UTC / RFC 3339 字符串）、`commit`（Git SHA）、`minimumOSVersion`（前置拦截低系统设备无效下载）、`releaseNotes`（纯文本，严禁 HTML 以免引入 `WKWebView`）、`sizeBytes`（整型字节数，客户端本地格式化）、`sha256`（64 位小写 hex 整包摘要，供 CLI 端到端校验）。v1 不引入锁死界面的强制更新字段。
3. **`manifest.plist` 最小兼容模板与双重百分号编码铁律**：
   - `manifest.plist` 仅生成 `items[0].assets[0]`（`kind = "software-package"`，`url` 做 XML 实体转义）与 `items[0].metadata`（`bundle-identifier`、`bundle-version`、`kind = "software"`、`platform-identifier = "com.apple.platform.iphoneos"`、`title`），不生成已废弃 MD5 或仅 iOS 26+ 支持的单值 `sha256`。
   - 构造 `itms-services://?action=download-manifest&url=<encodedManifestURL>` 时，必须对完整 `manifestURL` 仅保留 RFC 3986 `unreserved` 字符集（`A-Za-z0-9-._~`）进行百分号编码（严禁使用保留 `&`/`+`/`=` 的 `CharacterSet.urlQueryAllowed`），确保带预签名 Query 参数的清单地址经 `itunesstored` 单次解码后逐字节无损还原。
4. **私有 `Channel` 鉴权扩展边界与两级官方自托管架构**：
   - 鉴于 `itunesstored` 不共享 **Host App** 的任何 Header、Cookie 或 ATS 豁免且禁止 `127.0.0.1` 本机回环，客户端仅在阶段 1 拉取 `feed.json` 时开放可选自定义请求头钩子，配合动态 `manifestURL` 对接边缘预签名门卫。
   - 官网内置两级参考方案：**Tier 1 纯静态零代码方案**（Tailscale Serve `*.ts.net`、自有域名 + WireGuard/Surge Ponte + DNS-01 ACME、或公网静态源配 256-bit 高熵 Capability URL 路径前缀）与 **Tier 2 动态门卫方案**（轻量无状态 Cloudflare Worker 校验 Bearer Token 后实时签发短期 `manifestURL` 与私有 R2/S3 `GetObject` 预签名 `.ipa` 链接，绕开 SigV4 7 天硬过期死穴）；服务端 HTTP 契约明确要求 `feed.json`/`manifest.plist` 返回 `Cache-Control: no-store`、`.plist` 为 `text/xml`、`.ipa` 为 `application/octet-stream` 且支持精确 `Content-Length` 与 `Accept-Ranges: bytes`（禁开动态 gzip）。

## Considered Options

- **沿用 Sparkle XML Appcast 与混合字符串版本比较（已否决）**：多 `<item>` XML 与 SemVer 预发布号分段比较存在大量历史边界歧义；iOS `itms-services://` 总是单步全量覆盖安装，单 `Channel` 单当前构建 JSON + 正整数 `build` 体积更小、零歧义且对编码 Agent 生成最友好。
- **纯静态 `manifest.plist` 直接写死 AWS S3 / Cloudflare R2 SigV4 预签名链接（已否决）**：SigV4 `X-Amz-Expires` 硬上限为 7 天（604,800 秒），超过 7 天未发新包即全员 `403` 失效，且 R2 自定义域名不支持直接验证 S3 预签名参数。
- **固定文件名 `app.ipa` 原地覆盖（已否决）**：弱网 `Range` 续传期间遇到新包覆盖会导致字节偏移错位损坏安装包，且无法利用 CDN 不可变缓存。

## Consequences

- `Shepherd` 后续迁移接入 `iOSparkle` 时，其发布流将同步从旧版 `meta.json` / `app.ipa` 升级至标准 `feed.json` / `app-<build>.ipa`。
- 配套 CLI 的远端校验命令在面对 SigV4 `GetObject` 预签名 `.ipa` 地址时，不得假定可直接复用该地址发送 `HEAD` 请求（SigV4 绑定方法会对 `HEAD` 返回 `403`），需支持 `Range: bytes=0-0` 或流式 `GET` 校验。
