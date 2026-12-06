# CLI 与 App Store Audit

`iosparkle` 命令行工具把发布流程归结为四条命令：

| 命令 | 用途 |
| --- | --- |
| [`next-build`](#iosparkle-next-build) | 读取 Channel，输出下一个构建号。 |
| [`publish`](#iosparkle-publish) | 校验 IPA，并写入或上传 Channel 的四个文件。 |
| [`verify`](#iosparkle-verify) | 端到端检查已发布的 Channel。 |
| [`audit-appstore`](#iosparkle-audit-appstore) | 证明 App Store 归档中不含任何 iOSparkle 残留。 |

它是 `cli/` 下一个独立的 Swift 包，只依赖 macOS 系统框架，没有任何第三方依赖。

## 安装

从 [GitHub 最新 Release](https://github.com/justinyanme/iOSparkle/releases/latest) 下载经过签名和公证的通用二进制文件（`iosparkle-macos-universal.tar.gz`）及其 `SHA256SUMS` 文件，校验哈希值，然后把 `iosparkle` 放到 `PATH` 中（需要 macOS 13 或更高版本）：

```sh
curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/iosparkle-macos-universal.tar.gz
curl -fsSLO https://github.com/justinyanme/iOSparkle/releases/latest/download/SHA256SUMS
shasum -a 256 --check SHA256SUMS
tar -xzf iosparkle-macos-universal.tar.gz
mkdir -p "$HOME/.local/bin" && mv iosparkle "$HOME/.local/bin/"
```

也可以从源代码检出构建（需要 Swift 6 和 macOS 13 或更高版本）：

```sh
swift build -c release --package-path cli
alias iosparkle="$PWD/cli/.build/release/iosparkle"
```

也可以直接使用 `swift run --package-path cli iosparkle --help`，无需单独的构建步骤。

## 约定

- **用法**为 `iosparkle <command> [options]`。`iosparkle --help` 列出所有命令，`iosparkle <command> --help` 输出该命令确切的用法行，`iosparkle --version` 输出工具的版本。
- **选项**的值写作 `--option value` 或 `--option=value`。`--header` 和 `--ssh-option` 可以重复使用；其他选项只能出现一次。`--notes` 总是把下一个参数当作字面文本，即使它以 `-` 开头。
- **`--json`** 在标准输出上打印机器可读的结果。失败时，JSON 错误对象写到标准输出，一行人类可读的说明写到标准错误。
- **退出码。** 成功为 `0`，用法错误为 `64`，其他所有失败为 `1`。失败时不会向 Channel 写入任何内容，也不会输出任何成功信息，因此脚本只需信任退出码。
- **失败即关闭（fail closed）。** 无法读取的 Channel、无效的 Feed、无法通过无线方式安装的包：每一种都是错误，绝不会退回默认值。
- **`--channel-url`** 必须是绝对 URL。`publish` 要求 `https`；`next-build` 和 `verify` 也接受 `http`，以便检查本地测试主机。缺少末尾斜杠时会自动补上。包含用户名或密码的 URL 会被拒绝。
- **`--header "Key: Value"`** 添加一个请求头，可重复使用。请求头只随 `feed.json` 请求发送，与 Host App 的能力保持一致。
- **`--timeout <seconds>`** 是每个请求的超时时间，默认 `10`。
- **从不跟随重定向。** `3xx` 会作为错误报告，因此登录页永远不会被误当成缺失的 Feed。

## `iosparkle next-build`

```text
Usage: iosparkle next-build --channel-url <url> [--header "Key: Value"]... [--timeout <seconds>] [--json]
```

在不使用任何缓存的情况下读取 Channel 的 `feed.json`，输出下一次构建应使用的构建号。CI 任务借此获得单调递增的 `CFBundleVersion`，而无需在其他任何地方保存状态。

| `feed.json` 响应 | 输出 | 退出码 |
| --- | --- | --- |
| `200` 且 Feed 有效 | Feed 的 `build` 加一 | `0` |
| `404`——Channel 尚不存在 | `1` | `0` |
| 其他任何情况：`401`、`403`、`5xx`、重定向、超时、无效的 Feed，或为更新的 schema 编写的 Feed | 无输出；标准错误上输出一条错误 | 非零 |

只有直接返回的 `404` 才算作新 Channel。其他任何意外结果都会让命令失败，因此凭据问题或服务中断永远不会悄悄重置你的构建号。

```sh
BUILD=$(iosparkle next-build --channel-url https://ota.example.com/my-app-dev --header "Authorization: Bearer $FEED_TOKEN")
```

使用 `--json` 时：

```json
{"channelURL":"https://ota.example.com/my-app-dev/","currentBuild":118,"nextBuild":119,"status":"ok"}
```

## `iosparkle publish`

```text
Usage: iosparkle publish --ipa <path> --channel-url <url> (--out <dir> | --ssh <[user@]host:/remote/dir>)
       [--ipa-url <url>] [--manifest-url <url>] [--commit <sha>] [--notes <text> | --notes-file <path>]
       [--keep-builds <N>] [--ssh-port <port>] [--ssh-option <opt>]... [--force] [--json]
```

接收一个以设备方式签名的 IPA，生成完整的 Channel 目录：`app-<build>.ipa`、`manifest.plist`、`feed.json` 和 `index.html`。

```sh
iosparkle publish --ipa build/MyAppDev.ipa --channel-url https://ota.example.com/my-app-dev \
  --out ./channel --commit "$GIT_COMMIT" --notes-file notes.txt
```

```text
Published com.example.myapp.dev 1.4.0 (118) to /path/to/channel
```

### 写入前检查的内容

所有检查都在你的 Mac 上、针对 IPA 的一份私有副本进行。目标位置永远只是存放文件的地方。

**IPA**

- 它是一个普通文件，且是只包含一个 App 目录 `Payload/<Name>.app` 的 ZIP 归档。
- `Info.plist` 中的 `CFBundleIdentifier` 和 `CFBundleShortVersionString` 非空，`CFBundleVersion` 是正整数。
- `embedded.mobileprovision` 存在且可以解码，并且其描述文件允许无线安装：它列出了设备（`ProvisionedDevices`），或 `ProvisionsAllDevices` 为 true，或 `get-task-allow` 为 true。App Store 导出的 IPA 不满足其中任何一项，会被拒绝并提示：

  ```text
  An App Store Distribution profile cannot be installed over itms-services://. Sign the IPA with Development or Ad Hoc provisioning.
  ```

**现有的 Channel**（除非指定了 `--force`）

- 如果已经存在 `feed.json`，它必须有效，其 `bundleId` 必须与 IPA 的相同，且 IPA 的构建号必须严格大于它的 `build`：

  ```text
  IPA build 119 must be greater than Channel build 119. Use --force to override.
  ```

  `--force` 会一次性跳过这三项检查。用它来重新发布修正后的构建，或把 Channel 迁移到另一个 bundle identifier——绝不要用它来跳过签名。

### 写入的内容

- `app-<build>.ipa`：与 IPA 逐字节相同的副本，即使你的归档只对所有者可读，该副本也是所有人可读的（模式 `0644`）。
- `manifest.plist` 和 `feed.json`：根据 IPA 的 `Info.plist` 生成。`version`、`build`、`bundleId` 和 `minimumOSVersion` 分别来自 `CFBundleShortVersionString`、`CFBundleVersion`、`CFBundleIdentifier` 和 `MinimumOSVersion`。`sizeBytes` 和 `sha256` 根据同一份副本计算。`publishedAt` 是当前的 UTC 时间。
- `index.html`：一个自包含的安装页面，支持浅色和深色模式，包含标题、bundle identifier、版本与构建号、大小、发布时间、发布说明、Channel URL 的内联 SVG 二维码，以及安装链接。标题取 `CFBundleDisplayName`，没有则取 `CFBundleName`，再没有则用 bundle identifier。

随后，旧的安装包会被清理到你要求保留的数量，目录中无关的文件保持不动。

### 选项

| 选项 | 含义 |
| --- | --- |
| `--ipa <path>` | 要发布的 IPA。必填。 |
| `--channel-url <url>` | Channel 的 HTTPS URL；会写入 Feed 和安装页面。必填。 |
| `--out <dir>` | 把 Channel 写入本地目录。 |
| `--ssh <[user@]host:/remote/dir>` | 通过 SSH 把 Channel 上传到远程目录。`--out` 和 `--ssh` 必须且只能指定其一。 |
| `--ipa-url <url>` | 在 `manifest.plist` 中用作安装包地址的绝对 HTTPS URL，替代 `<channel URL>/app-<build>.ipa`。适用于放在 CDN 或存储桶中的安装包。 |
| `--manifest-url <url>` | 作为 Feed 的 `manifestURL` 写入的绝对 HTTPS URL，替代 Channel 目录中的 `manifest.plist`。适用于由 Channel 前面的网关提供的 manifest。 |
| `--commit <sha>` | 作为 `commit` 写入 Feed。 |
| `--notes <text>` 或 `--notes-file <path>` | 作为 `releaseNotes` 以纯文本写入 Feed。两者只能指定其一。 |
| `--keep-builds <N>` | 保留多少个安装包，包括新的这个。默认 `2`。必须是正整数。 |
| `--ssh-port <port>` | `--ssh` 使用的 SSH 端口。`1` 到 `65535`。 |
| `--ssh-option <opt>` | 额外的 `ssh` 选项，以 `-o` 传入。可重复使用；仅与 `--ssh` 一起使用。 |
| `--force` | 跳过针对现有 Channel 的检查。 |
| `--json` | 以 JSON 输出结果。 |

使用 `--json` 时：

```json
{"build":118,"bundleId":"com.example.myapp.dev","channelURL":"https://ota.example.com/my-app-dev/","destination":"/path/to/channel","sha256":"…","sizeBytes":2222,"status":"ok","version":"1.4.0"}
```

### 原子发布，目标端无需任何软件

无论选择哪种目标位置，读取方永远不会看到发布了一半的 Channel，发布失败也会让之前的版本保持完好。

**`--out`** 在目标旁边构建新目录，然后通过一次原子重命名替换进去。需要保留的安装包使用硬链接，因此不会重复占用空间。目标旁边的锁目录可防止两次发布交错进行。

**`--ssh`** 以批处理模式使用系统的 `ssh` 和 `scp`，因此需要密钥认证，且从不弹出交互提示。它把四个文件上传到与目标位于同一文件系统的暂存目录，对需要保留的安装包创建硬链接（文件系统不允许时改为复制），然后用 `mv` 把 Channel 路径切换到新的发布目录。此后 Channel 路径是指向当前发布目录的符号链接，Web 根目录默认会跟随它。如果在切换之前出现任何失败，暂存目录会被删除，Channel 保持原样。远程主机只需要一个 POSIX shell：不需要 Python，不需要 `plutil`，也不需要一个必须与本地版本保持同步的脚本。

```sh
iosparkle publish --ipa build/MyAppDev.ipa --channel-url https://ota.example.com/my-app-dev \
  --ssh deploy@ota.example.com:/var/www/ota/my-app-dev
```

## `iosparkle verify`

```text
Usage: iosparkle verify --channel-url <url> [--ipa <local.ipa>] [--header "Key: Value"]... [--timeout <seconds>] [--json]
```

完全按照 Host App 和系统安装程序的方式获取已发布的 Channel，并检查每个部分彼此一致。

```sh
iosparkle verify --channel-url https://ota.example.com/my-app-dev --ipa build/MyAppDev.ipa
```

```text
Verified com.example.myapp.dev 1.4.0 (118), 2222 bytes, SHA-256 db4929592b16fb031d1f5261902a741611fd18d995fdc75dc5d85d85da3eb530
```

依次进行：

1. **Feed。** 带上你的 `--header` 值执行 `GET feed.json`。必须返回 `200` 和有效的 Feed。
2. **Manifest。** 对 manifest URL 执行 `GET`——即 Feed 的 `manifestURL`，或 Channel 中的 `manifest.plist`。它必须是 XML 属性列表，其 `bundle-identifier` 等于 Feed 的 `bundleId`，`bundle-version` 是 Feed 的 `version` 或 `build`，并且包含一个使用绝对 HTTPS URL 的 `software-package` 资源。
3. **安装包。** 一次流式 `GET`，带 `Accept-Encoding: identity`。响应必须是 `200`，且 `Content-Length` 为正数，在 Feed 提供 `sizeBytes` 时与之相等；接收到的字节数必须等于 `Content-Length`；在 Feed 提供 `sha256` 时，流式传输过程中计算的 SHA-256 必须与之相等。
4. **本地 IPA**（使用 `--ipa` 时）。本地文件的大小和 SHA-256 必须与下载内容一致。

安装包始终用 `GET` 获取，从不用 `HEAD`。SigV4 预签名 URL 只对一种方法签名，对 `GET` 预签名的 URL 发送 `HEAD` 会得到 `403`；而普通的 `GET` 对静态安装包和预签名安装包都适用。这也是 `verify` 可以安全地用于配有动态预签名服务的 Channel 的原因。

使用 `--json` 时：

```json
{"bundleId":"com.example.myapp.dev","build":118,"channelURL":"https://ota.example.com/my-app-dev/","sha256":"…","sizeBytes":2222,"status":"ok","version":"1.4.0"}
```

`verify` 不检查 MIME 类型或缓存头。[自托管与私有 Channel](self-hosting.md) 提供了检查这些内容的三条 `curl` 命令。

## `iosparkle audit-appstore`

```text
Usage: iosparkle audit-appstore <archive-or-ipa-path> [--json]
       iosparkle audit-appstore --path <path> [--json]

Accepts an .xcarchive, .ipa, or .app. Use -- before a positional path starting with '-'.
```

**App Store Audit** 用来证明你即将提交的产物不包含任何自更新代码，也不包含任何可能暴露自更新功能的元数据。它对产物内的 `.app` bundle 运行五项检查，只有在没有任何一项失败时才以 `0` 退出。

```text
App Store Audit passed — /path/to/build/MyApp.xcarchive
✓ Bundle tree [pass]
✓ Info.plist hygiene [pass]
✓ Mach-O raw bytes [pass]
✓ dSYM symbols [pass]
✓ Provisioning profiles [pass]
```

失败时，每条发现会列在对应的检查下，并附上它在产物内的路径：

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

### 五项检查

1. **Bundle tree（bundle 目录树）。** `.app` 目录中任何位置的条目名称都不得包含 `iosparkle`——无论是框架、资源 bundle、App 扩展还是文件。比较时忽略大小写、变音符号和全角形式，因此 `IoSparkle.framework` 和 `ｉＯＳｐａｒｋｌｅ.bundle` 同样会被发现。每个符号链接都会被检查：其目标文本不得包含 `iosparkle`，且必须解析到 bundle 内部的位置。悬空、循环和指向 bundle 外部的链接都会失败。框架内部的版本化链接（`Versions/Current`）没有问题。

2. **Info.plist hygiene（Info.plist 卫生）。** bundle 中的每个 `Info.plist`——App 本身的，以及每个扩展、框架和资源 bundle 的——都会被读取，无论是二进制还是 XML 格式。`LSApplicationQueriesSchemes` 和 `CFBundleURLTypes/CFBundleURLSchemes` 都不得声明 `itms-services`（不区分大小写）。缺失或损坏的 `Info.plist` 会判定为失败，而不是被跳过。iOSparkle 不需要任何此类声明，因为它直接打开安装 URL，而不是查询该 scheme，所以干净的项目无需删除任何内容即可通过。

3. **Mach-O raw bytes（Mach-O 原始字节）。** 每个文件头表明其为 Mach-O 的普通文件——无论是 thin 还是 fat、哪种字节序、每一个 slice——都会作为原始字节读取，并以不区分大小写的方式搜索 `iosparkle`、`itms-services` 和 `download-manifest`。每一个都必须出现零次。读取原始字节正是这项检查可信的关键：Xcode 在归档时会剥离本地符号，因此对发布的二进制文件运行 `nm` 什么也报告不出来，而 `itms-services://?action=download-manifest&url=` 字符串字面量却仍然留在 `__TEXT,__cstring` 段中。仅仅与 Mach-O 共用魔数的文件（例如 Java class 文件）会被识别并跳过。

4. **dSYM symbols（dSYM 符号）。** 归档 `dSYMs` 目录中的每个 DWARF 文件都会用 `xcrun nm -a -j -arch all` 读取，并用 `xcrun swift-demangle --compact` 还原符号名。任何位于 `iOSparkle.` 命名空间中的符号都会导致失败，无论是以还原后的形式还是以 mangled 形式（`9iOSparkle`）出现。没有 dSYM bundle 的 `.xcarchive` 会失败，并提示你把 *Debug Information Format* 设为 *DWARF with dSYM File*。对于单独的 `.ipa` 或 `.app`，会按确切名称在产物内部及其旁边查找配套的 dSYM bundle，存在则扫描；如果没有，这项检查会给出一条提示（advisory）并通过。这就是在 CI 中审计 `.xcarchive` 的原因：只有它携带符号。

5. **Provisioning profiles（描述文件）。** bundle 中的每个 `embedded.mobileprovision`——App 本身的以及每个扩展的——都会用 `security cms -D` 解码。如果描述文件列出了设备（`ProvisionedDevices`）、覆盖所有设备（`ProvisionsAllDevices`）或允许调试（`get-task-allow`），检查就会失败：这说明提交审计的是 Development、Ad Hoc 或 In-House 构建，而不是 App Store 构建。没有描述文件的归档会通过。

### 退出码与 JSON

没有任何检查失败时退出码为 `0`，否则为 `1`。每项检查的状态为 `pass`、`fail` 或 `advisory`；只有 `fail` 会影响退出码。

使用 `--json` 时：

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

`artifactType` 为 `xcarchive`、`ipa` 或 `app`。一条发现的形式为 `{ "path", "message" }`，Mach-O 字节匹配还会附带 `marker` 和 `hitCount`。`advisories` 会重复列出每条提示性发现的消息。

### 构建值得审计的归档

审计只能为交给它的产物担保，因此要以对抗的方式构建这个产物：先构建开发归档，再在同一个产物目录中、紧挨着它构建发布归档。Xcode 通常会给每个归档分配各自的产物目录，这会把开发变体遗留下的 `iOSparkle.swiftmodule` 藏起来；而共用一个目录时，发布归档会紧挨着它编译，此时单纯的 `canImport` 就会误判。本仓库中的 `scripts/ci-verify-audit.sh` 正是对示例项目运行这道关卡。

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

以下五条规则让结果具有意义：

- **审计之前，两个归档都必须以 `0` 退出。** 链接步骤失败会留下不完整的 bundle，对这种残留物的审计会因为错误的原因而通过。
- **先删除过期的归档**，并审计 `.xcarchive` 而不是导出的 `.ipa`，这样 dSYM 符号检查才会运行。即使共用产物目录，`DWARF_DSYM_FOLDER_PATH` 这一行也能让每个归档的 dSYM 仍可被收集。
- **保留阳性对照。** 审计开发归档必须失败。如果它通过了，说明审计是盲的，发布归档的审计通过也就证明不了任何事。
- **共用产物目录，并使用绝对路径。** 正是 `CONFIGURATION_BUILD_DIR` 让这道关卡可信：没有它，每个归档都在自己的目录中编译，永远看不到遗留的模块。路径必须是绝对路径，因为本地包的构建步骤在包自身的目录中运行，相对路径会以该目录为基准解析。
- **审计归档，而不是单独的 `.app`。** 归档中的二进制文件已被剥离且带有 dSYM，因此五项检查都会运行。普通构建得到的未剥离 `.app` 仍带有调试路径，而名称中包含 `iosparkle` 的检出目录会让原始字节检查因无害的字符串而误报。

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

检查的两个方向密不可分，并在每个 pull request 上运行：发布归档必须通过，开发归档必须失败。`scripts/ci-verify-audit.sh` 对 `Examples/` 中的两个示例项目做的正是这件事。
