# 故障排查

问题按出现的位置分组：更新提醒、Feed、设备、构建、发布，以及 App Store Audit。请从与你所见情况相符的小节开始。关于采用前的疑问、私有网络与公网托管的取舍，以及测试人员上手时的常见问题，请参阅[常见问题](faq.md)。

有一个工具贯穿始终：**开发版更新**页面。设置中的 `IOSparkleDebugSection` 会显示已安装的构建、Channel 的 Feed、某个操作被禁用的确切原因，以及**立即检查**和**重置已忽略更新**两个按钮。

## 更新提醒从未出现

大多数情况下，这正是更新器在履行职责。下表每一行都是一种有意为之的抑制。

| 情形 | 你看到的现象 | 怎么办 |
| --- | --- | --- |
| 在 Xcode 中以 `Debug` 运行 | 没有自动提醒。 | 打开**开发版更新**并轻点**立即检查**（它会获取并提供更新），或者设置 `allowsAutomaticChecksInDebugBuilds: true`。 |
| iOS 模拟器 | 没有提醒。操作行被禁用，并显示*模拟器不支持无线安装。* | 在真机上安装。Feed 仍会显示，可用于检查布局和元数据。 |
| 设备系统低于 `minimumOSVersion` | 没有提醒。该行被禁用，并显示*需要 iOS 17.0 或更高版本*。 | 升级设备系统，或者发布一个 Feed 中 `minimumOSVersion` 更低的构建。 |
| 用户轻点了**稍后** | 该构建在之后的任何一次启动中都不会再被提供。它按 Channel 和 bundle identifier 分别记录，并且在更新后依然保留。 | **开发版更新 ▸ 重置已忽略更新**，或者发布一个更新的构建：忽略只对单个构建生效。 |
| 处于节流间隔内 | 距上次自动检查不到 30 秒就回到 App，不会再发起新的检查。 | 轻点**立即检查**（它从不受节流限制），或者稍等片刻。 |
| 屏幕上已有另一个模态视图 | 本次检查会跳过提醒，等到节流间隔过后的下一次场景激活再尝试，同时 `state` 仍保持*发现新版本*。 | 已有其他弹窗或面板展示时属于预期行为。如果检查到来时 App 经常处于某个流程中途，请用 `isBusy` 声明这一点，并在更合适的时机从你自己的 UI 中展示。 |
| 在 XCTest 或 UI 测试（`XCUIApplication`）下运行 | 不进行网络检查，也没有提醒。 | 符合预期。请用 `IOSparkleUpdater.preview(state:)` 测试你的 UI。 |
| `isBusy` 返回了 `true` | 没有提醒。 | 符合预期；发现更新的那次检查仍然更新了 `state`。 |

如果以上各行都不适用，那就是 Feed 本身被忽略了。更新器对此从不显示错误，因此请直接检查 Feed。

## Feed 被忽略或不可用

**开发版更新显示*暂不可用*。** 上一次检查失败了。在同一网络下用浏览器打开 `<channel URL>feed.json`，然后：

| 你看到的内容 | 原因 | 解决方法 |
| --- | --- | --- |
| 登录页、`401` 或 `403` | 该 Channel 是私有的。 | 用你的访问网关所要求的凭据配置 `feedHeaders`，例如 `["Authorization": "Bearer <token>"]`。 |
| 重定向 | Host App 只跟随 `https` 重定向，而 `iosparkle` 工具不跟随任何重定向。 | 将 `channelURL` 指向最终的 `https` 地址。 |
| 错误页或 `404` | `channelURL` 有误，或者尚未发布任何内容。 | `iosparkle verify --channel-url <url>` 会告诉你哪一步失败。 |
| 有效的 JSON，但 `bundleId` 不同 | 该 Feed 是为另一个 App 或变体发布的。 | Host App 会忽略 `bundleId` 与自身不符的 Feed。请发布正确的 IPA，或者修正 Channel URL。对于 `.dev` App，Feed 的 `bundleId` 必须是 `com.example.myapp.dev`。 |
| `"schemaVersion"` 大于 `1` | 该 Feed 由更新版本的发布工具写入。 | 升级 iOSparkle。 |
| `"schemaVersion": 1.0`、`"build": 118.0` 或某个字段为 `null` | 整数必须是整数字面量，可选字段必须省略，而不是设为 `null`。 | 重新生成 Feed。`iosparkle verify` 会指出有问题的字段。 |
| URL 以 `http://` 开头 | Channel URL 必须是 `https`。 | 使用 `https`。否则更新器根本不会发出任何请求。 |

**开发版更新显示*尚未加载频道更新列表。*** 轻点**立即检查**即可运行首次检查。

**发布后 Feed 仍是旧的。** 设备与源站之间的某个缓存仍在提供旧的 `feed.json` 或 `manifest.plist`。这两个文件都必须带 `Cache-Control: no-store` 发送。Host App 会请求不经缓存的获取，但 CDN 不一定会遵守。

**“打开频道页面”报告*无法打开频道页面。*** Safari 拒绝了该 URL，或者 Channel URL 不是 `https`。

## 设备无法安装

关于本节的每一项，首先要知道：Host App 把安装 URL 交给 iOS 之后，下载由系统安装程序执行，而不是由 App 执行。安装程序会显示它自己的错误，并且从不向 App 回报。

### 拒绝覆盖安装 App Store 版本

**症状。** 设备上已装有 App Store 或 TestFlight 版本，安装 OTA 构建时失败并显示*无法安装*之类的消息，或者只有删除 App Store 版 App 并丢失其数据后才能安装。

**原因。** 两个构建使用相同的 bundle identifier。只有当现有 App 本身是通过描述文件安装的，iOS 才会用 OTA 安装包覆盖安装它。App Store 构建并不是这样安装的。

**解决方法。** 给接收 OTA 更新的 App 一个以 `.dev` 结尾的独立标识符，并发布与之匹配的 Channel。

- Dual-Target：将 `MyAppDev` 的 `PRODUCT_BUNDLE_IDENTIFIER` 设为 `com.example.myapp.dev`。
- Single-Target：将 `PRODUCT_BUNDLE_IDENTIFIER[config=Debug]` 和 `PRODUCT_BUNDLE_IDENTIFIER[config=DevOTA]` 设为 `com.example.myapp.dev`。
- IPA 的 `CFBundleIdentifier`、Feed 的 `bundleId` 以及 manifest 的 `bundle-identifier` 都必须是 `com.example.myapp.dev`。`iosparkle publish` 会从 IPA 推导出这三者，因此只要用正确的配置归档正确的目标就足够了。

这样两个 App 就能在设备上共存，每次 OTA 更新都会原地替换上一个 OTA 构建。

### “未受信任的开发者”，或安装后 App 无法启动

为开发而签名的构建，在设备明确表示信任之前不会被信任。

- 首次尝试启动之后，打开**设置 › 通用 › VPN与设备管理**，选择你的开发者证书，然后轻点**信任**。
- 在 iOS 16 及更高版本上，开发签名的 App 还需要开启**开发者模式**：**设置 › 隐私与安全性 › 开发者模式**，然后重启设备。首次从 Xcode 运行到该设备时，Xcode 会提示开启它；通过无线方式安装的构建无法替你完成这一步。
- Ad Hoc 描述文件同样需要开发者模式。

### 设备不在描述文件中

**症状。** 下载完成后安装失败。

**原因。** 无线安装只适用于授权了设备的描述文件：Development 和 Ad Hoc 描述文件会列出设备标识符；In-House 描述文件涵盖所有设备。

**解决方法。** 在你的开发者账户中注册该设备的标识符，重新生成描述文件，重新归档并发布。该标识符就是 Xcode **Devices and Simulators** 窗口中该设备的 *Identifier* 字段。同时确认描述文件没有过期：Development 和 Ad Hoc 描述文件会在 12 个月后过期。

### 轻点“安装”后没有开始下载

**症状。** 系统对话框出现且用户已确认，但安装以错误告终，或者一直停在*等待中*。

安装程序无法获取 manifest 或安装包。它运行在独立的进程中，不会附带 Host App 的任何请求头或 cookie，也不会沿用 App 的任何证书例外，所以请用一个什么都不额外发送的客户端检查这两个 URL：

```sh
curl -sS -o /dev/null -w '%{http_code} %{content_type}\n' https://ota.example.com/my-app-dev/manifest.plist
curl -sS -o /dev/null -r 0-0 -w '%{http_code} %{content_type}\n' https://ota.example.com/my-app-dev/app-118.ipa
```

| `curl` 显示 | 原因 | 解决方法 |
| --- | --- | --- |
| `401` 或 `403` | 源站要求安装程序无法提供的认证：Basic 认证、会话 cookie、必需的请求头。 | 以无认证的方式提供 manifest 和安装包，或者使用签名的短时效 URL（[自托管与私有 Channel](self-hosting.md)）。 |
| `200` 且为 `text/html` | 返回的是登录页或错误页而不是 manifest，或者 manifest 的类型标注错误。 | 查看响应体。以 `text/xml` 提供 `manifest.plist`，且不加认证。 |
| manifest 返回 `302` 或 `307` | 发生了重定向。某些 iOS 版本无法正确处理重定向到带签名查询字符串的 manifest URL。 | 直接以 `200` 提供 manifest。 |
| `200` 但没有 `Content-Length`，或者带有 `Transfer-Encoding: chunked` | 安装包被转换了。 | 以 `application/octet-stream` 提供安装包，带精确长度，不做动态压缩。 |
| 证书错误 | 设备不信任该证书。 | 参见下一节。 |
| 设备处于私有网络或 VPN 中 | 安装程序使用系统解析器和系统路由。 | 确认从设备本身能访问该主机。 |

同样的 `curl` 命令加上 `-H "Authorization: Bearer …"` 后，对 `feed.json` 应当依然可用。那是 Host App 发出的唯一请求，也是唯一能携带请求头的请求。

### TLS：私有 CA、App Transport Security、Tailscale

**症状。** 从 Mac 能访问 manifest，但设备始终停在*等待中*，或者设备上的 Safari 发出证书警告。

安装程序使用系统信任库实施 App Transport Security，不采用 Host App 的任何例外。App 的 `Info.plist` 中的 `NSAllowsArbitraryLoads` 或 `NSExceptionDomains` 条目对它毫无影响。

- **自签名证书或私有 CA。** 证书链必须终止于设备信任的 CA。私有根证书只有在每台设备上都已安装，*并且*在**设置 › 通用 › 关于本机 › 证书信任设置**中启用了完全信任时才有效。优先使用公共 CA 签发的证书。对于只能通过隧道访问的主机，这意味着使用 ACME **DNS-01** 证书，它通过 DNS 记录证明域名所有权，不需要开放任何端口。
- **Tailscale。** iPhone 必须已连接 Tailscale App，并且该 tailnet 必须启用 MagicDNS 和 HTTPS。在设备上测试：用 Safari 打开 `https://<machine>.<tailnet>.ts.net/my-app-dev/feed.json`。如果 Safari 能连上，安装程序也能。
- **旧版 TLS。** 要求 TLS 1.2 或更高版本，并支持前向保密。

查看主机出示的证书：

```sh
openssl s_client -connect ota.example.com:443 -servername ota.example.com </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -dates
```

### `127.0.0.1` 永远行不通

安装程序拒绝从设备自身获取内容。位于你 Mac 上的 Channel 必须能让设备通过名称访问。

### App 退出后什么也没发生

**症状。** 用户轻点了**更新**，App 立即关闭，但更新没有安装，或者过了很久才安装。

App 立即关闭是正确的：系统接受安装请求后，更新器会保存场景恢复状态，运行可选的退出 hook（最长 `exitHookTimeout`，默认 2 秒），然后退出，以便安装程序替换 App。进度显示在主屏幕图标上。如果图标一直停在*等待中*或报告错误，说明安装程序无法获取 manifest 或安装包；参见[轻点“安装”后没有开始下载](#轻点安装后没有开始下载)。

永远不完成的 hook 会被超时截断，因此它无法拖住安装。如果你需要超过两秒，请有意识地调高 `exitHookTimeout`。

## 构建失败

| 诊断信息 | 原因 | 解决方法 |
| --- | --- | --- |
| `main actor-isolated default value in a nonisolated context` | `IOSparkleUpdater` 被创建为某个非 `@MainActor` 类型的存储属性默认值，或者被创建为全局 `let`。 | 在 `@MainActor` 类型中创建它：SwiftUI 的 `App` 或 `View`、`UIResponder` 子类，或者你标记为 `@MainActor` 的类型。 |
| 构建上架目标时出现针对 `...IOSparkle...` 的 `Undefined symbols` | 某个源文件用 `#if canImport(iOSparkle)` 做条件编译，而开发变体被构建到同一个 products 目录之后，这个条件就会变为 `true`。 | 改用 `#if IOSPARKLE_ENABLED`（或项目自己的开发标志）做条件编译，并确保上架配置中没有设置它。 |
| `default argument cannot be both main actor-isolated and @concurrent` | 一个在主 actor 之外 await 的 `beforeExitForInstall` 闭包被内联写在 `IOSparkleUpdater(…)` 调用中。 | 在单独的语句中声明 `Configuration` 再传入：参见[编写退出 hook](client-sdk.md#编写退出-hook)。 |
| `Unable to resolve module dependency: 'iOSparkle'` | 项目引用了该包，但没有链接到目标中。 | 目标需要同时具备三项：包引用、其 *Frameworks, Libraries, and Embedded Content* 中的 `iOSparkle` 产品，以及其 *Link Binary With Libraries* 阶段中的 `iOSparkle` 条目（即 `project.pbxproj` 中的 "iOSparkle in Frameworks"）。 |

## 发布问题

下面每条消息都由 `iosparkle` 工具输出到标准错误。

| 消息 | 原因 | 解决方法 |
| --- | --- | --- |
| `feed.json returned HTTP 404`（来自 `verify`） | 该 Channel URL 下没有发布任何内容。 | 先发布，或者修正 URL 的路径。 |
| `feed.json returned HTTP 401` 或 `403` | 该 Channel 是私有的。 | 添加 `--header "Authorization: Bearer <token>"`。 |
| `feed.json returned HTTP 302`（或其他 `3xx`） | 该 URL 发生了重定向，通常是从 `http` 跳转到 `https`，或者跳到登录页。该工具不跟随任何重定向。 | 使用最终的 `https` URL。 |
| `Could not fetch feed.json: …` | 网络、DNS、TLS 或超时问题。 | 检查主机；如果只是慢，就调高 `--timeout`。 |
| `--channel-url must be an absolute HTTPS URL.` | `publish` 需要 `https`；该 URL 包含凭据或者没有主机。 | 修正 URL。 |
| `IPA build 119 must be greater than Channel build 119. Use --force to override.` | 该构建已经发布过。 | 用 `iosparkle next-build` 取下一个编号。 |
| `Channel bundleId '…' differs from IPA bundleId '…'. Use --force to override.` | 该 IPA 属于另一个 App 或变体。 | 归档正确的目标。 |
| `IPA SHA-256 mismatch with feed.json.` | `app-<build>.ipa` 下提供的是另一个文件，或者缓存提供的是旧文件。 | 安装包名称是不可变的：用新的构建编号重新发布，并清除缓存。 |
| `IPA size mismatch. feed.json specifies … bytes, Content-Length is …` | 同上，或者源站转换了安装包。 | 同上。 |
| `IPA response requires a positive Content-Length.` | 源站没有发送长度。 | 将安装包作为静态 `application/octet-stream` 提供。 |
| `manifest.plist bundle-identifier does not match feed.json bundleId '…'` | manifest 和 Feed 被分别编辑过。 | 用 `publish` 重新生成两者。 |
| `manifest.plist requires a software-package asset with an absolute HTTPS IPA URL.` | manifest 中的安装包 URL 不是 `https`。 | 给 `--ipa-url` 传入 `https` URL。 |
| `An App Store Distribution profile cannot be installed over itms-services://…` | 该 IPA 是为 App Store 导出的。 | 使用 `development` 或 `release-testing` 方式导出。 |
| `OTA installation requires a signed iOS build with embedded.mobileprovision.` | 该 IPA 未签名。 | 导出已签名的构建。 |
| `CFBundleVersion must be a positive integer.` | 归档的构建编号为空或者不是数字。 | 设置 `CURRENT_PROJECT_VERSION`，通常取自 `iosparkle next-build`。 |
| `Existing feed.json is invalid: …. Use --force to replace it.` | Channel 中已有一个不是有效 v1 文档的 Feed。 | 如果确有此意，使用 `--force`。 |
| `Could not lock Channel directory '…'` | 另一次发布正在进行，或者某次发布被中断，在 Channel 旁留下了 `.iosparkle-lock-<name>`。 | 等待；或者在确认没有发布正在进行后，删除残留的锁目录。 |
| `--ssh requires [user@]host:/remote/dir …` | `--ssh` 目标不是绝对目录路径，或者包含 `..`。 | 使用 `user@host:/absolute/path`。 |
| `SSH Channel operation failed …` | `ssh` 无法完成认证；它以批处理模式运行，从不提示输入。 | 配置密钥认证。用 `ssh -o BatchMode=yes user@host true` 测试。 |

## App Store Audit 发现的问题

每条发现都会给出产物内部的路径。它们的含义都相同：iOSparkle 的代码或元数据进入了上架构建。

| 发现 | 含义 | 解决方法 |
| --- | --- | --- |
| `Bundle entry name contains iOSparkle.` | 嵌入了名称中含有 iOSparkle 的框架、bundle 或文件。 | 从上架目标的 *Frameworks* 和 *Copy Bundle Resources* 中移除该包。 |
| `Remove itms-services from LSApplicationQueriesSchemes.` 或 `… from CFBundleURLTypes/CFBundleURLSchemes.` | 某个 App 扩展或 App 本身声明了该 scheme。iOSparkle 并不需要它。 | 删除该声明。 |
| `Found N raw byte match(es) for iosparkle`、`itms-services` 或 `download-manifest` | 来自 iOSparkle 的字符串字面量被编译进了上架二进制文件。 | 常见原因是用 `#if canImport(iOSparkle)` 而不是显式条件做条件编译，或者在上架配置中仍定义了 `IOSPARKLE_ENABLED`。请改用 `#if IOSPARKLE_ENABLED`，且只为开发变体定义该条件，然后重新构建。 |
| `Found iOSparkle symbol '…'` | iOSparkle 被链接进了上架二进制文件；即使经过剥离，其符号仍保留在 dSYM 中。 | 从上架目标中移除该包依赖。在 Single-Target 方案中，保留 `EXCLUDED_SOURCE_FILE_NAMES[config=Release] = iOSparkle.o`。 |
| `ProvisionedDevices is present`、`ProvisionsAllDevices is true` 或 `get-task-allow is true` | 该产物是 Development、Ad Hoc 或 In-House 构建，而不是 App Store 构建。 | 使用 App Store 签名归档，或者用 `CODE_SIGNING_ALLOWED=NO` 生成未签名的发布归档。 |
| `No dSYM bundles found.` | 该归档中没有可供检查的符号。 | 将 *Debug Information Format* 设为 *DWARF with dSYM File*，然后重新归档。 |
| `No companion dSYM bundles for this .ipa.`（建议性） | 审计了不带 dSYM 的单独 `.ipa` 或 `.app`。检查虽然通过，但实际上无法执行。 | 审计 `.xcarchive`。 |
| `Expected exactly one .app in Applications; found 0` | 该路径不是 App 归档。 | 传入 `.xcarchive` 本身，而不是其中的某个文件夹。 |
| `Could not decode embedded.mobileprovision` | 描述文件已损坏。 | 重新归档。 |

**审计在单独的 `.app` 上失败，但在归档上通过。** 普通构建产出的 `.app` 未经剥离，仍包含调试路径。如果检出目录的名称中含有 `iosparkle`，原始字节检查就会匹配到这些路径，并以 `Found N raw byte match(es) for iosparkle` 失败。请审计 `.xcarchive`（其二进制文件已剥离），或者像 Xcode 那样先剥离一个副本：`xcrun strip -D MyApp.app/MyApp`。真正的残留在剥离后依然存在；调试路径则不会。

**审计在本应失败时通过了。** 有两种情况会让审计失去意义：

- 构建失败了，但仍然审计了它不完整的 `.app`。链接步骤失败会留下一个没有二进制文件的 bundle，自然什么也找不到。每次 `xcodebuild` 都必须以 `0` 退出，才能审计其产物；并且必须先删除过期的归档。
- 审计的归档不对。用正向对照来确认：`iosparkle audit-appstore build/MyAppDev.xcarchive` 必须以非零状态退出。如果它通过了，请先查明原因，再去相信上架归档的通过结果。

## 寻求帮助

报告问题时，请附上：**开发版更新**页面（已安装构建、频道更新列表各行，以及任何被禁用的操作）、`iosparkle verify --channel-url <url>` 的输出、涉及 App Store Audit 时 `iosparkle audit-appstore` 的输出，以及[轻点“安装”后没有开始下载](#轻点安装后没有开始下载)中的两条 `curl` 命令。不要包含真实的域名和令牌；将它们替换为 `ota.example.com`。
