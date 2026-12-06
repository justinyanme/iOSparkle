# 常见问题

关于签名、设备安装、私有网络和 App Store 合规的解答。命令行诊断和错误信息请参见[故障排查](troubleshooting.md)。

## 适用范围、签名与 App Store 合规

### iOSparkle 与 TestFlight 有何不同？我需要 Apple Developer Enterprise 账号吗？

标准的 99 美元 Apple Developer Program 账号即可直接使用，只需采用 **Development** 或 **Ad Hoc**（`release-testing`）导出。你不需要 Apple Developer Enterprise（`In-House`）账号，构建几秒钟就能发布到你的 **Channel**，无需排队等待 Beta App Review。

代价在于设备范围：Development 和 Ad Hoc 描述文件只授权一份固定的已注册设备 UDID 列表（受 Apple 每个产品系列每年设备数量上限的限制）。因此，iOSparkle 非常适合内部和团队的快速迭代，而 TestFlight 仍然是大范围外部 Beta 分发的合适工具。

### 接入 iOSparkle 会导致 App Store 审核被拒吗？

不会，前提是待发布的目标始终不编译 iOSparkle。采用[双 Target 或单 Target 隔离](quickstart.md#1-选择隔离模式)后，App Store 变体既不链接 `iOSparkle`，也不定义 `IOSPARKLE_ENABLED`，待发布的二进制文件中不会留下任何自更新代码、符号或 `itms-services://` 字符串。

提交前，请对每个待发布的归档运行 `iosparkle audit-appstore`（[CLI 与 App Store Audit](cli-and-audit.md#iosparkle-audit-appstore)）；只有当全部五项检查都确认没有任何残留时，它才会以退出码 `0` 通过。

### 更新能在后台静默安装吗？为什么轻点“更新”后 App 会关闭？

不能。除 MDM 管理的设备外，iOS 在开始无线更新之前，始终要求用户通过系统安装对话框确认。

你确认后，`IOSparkleUpdater` 会保存场景恢复状态，运行 `beforeExitForInstall` 钩子（如果有；受 `exitHookTimeout` 限制，默认 2 秒），然后立即终止进程，这样 iOS 才能替换 App 包，而不会与正在运行的 App 发生死锁（[编写退出 hook](client-sdk.md#编写退出-hook)）。下载和安装进度会显示在主屏幕的图标上。

## 设备安装

### 为什么链接能正常打开，有人的 iPhone 却无法安装构建，或者安装后无法打开？

物理设备上几乎所有的安装失败都源于以下四个原因：

1. **嵌入的描述文件（`embedded.mobileprovision`）中缺少该设备的 UDID。** 签名证书标识的是你的开发者团队，而 `.ipa` 内的 Development 或 Ad Hoc 描述文件列出的是允许安装该包的具体设备。在 Apple Developer 门户中添加新设备 UDID，**不会**追溯授权已经发布到 Channel 上的 `.ipa` 文件——你必须重新生成描述文件，重新归档并导出，再用新的构建运行 `iosparkle publish`。
2. **这台手机从未通过 Xcode 运行过 App（开发者模式与证书信任）。** 在 iOS 16 及更高版本上，Development 和 Ad Hoc 构建都需要开启 **设置 › 隐私与安全性 › 开发者模式**（并重启）。通过 USB 或无线调试连接时，Xcode 会提示开启开发者模式，但 OTA 安装无法替你开启它。首次安装开发签名的构建时，还需要在 **设置 › 通用 › VPN 与设备管理** 中信任签名证书。
3. **Bundle ID 与 App Store 或 TestFlight 安装冲突。** 如果某个 App 与 OTA 包的 Bundle ID 相同，iOS 会拒绝覆盖安装，除非该 App 本身也是通过描述文件安装的。为开发变体分配专用的 `.dev` 标识符，例如 `com.example.myapp.dev`，这样两个构建就能在同一台设备上共存，OTA 更新也会原地替换开发构建，而不会删除 App Store 版 App 或丢失其数据（[为什么要使用独立的 `.dev` Bundle ID](quickstart.md#为什么要使用独立的-dev-bundle-id)）。
4. **iOS 系统安装器无法通过受信任的 HTTPS 获取 `manifest.plist` 或 `.ipa`。** 移交之后，由一个独立的系统进程获取这两个文件，它不会带上 **Host App** 的任何请求头、Cookie 或 `Info.plist` 证书例外。请确认设备处于 Channel 所在的网络中，并且信任其 TLS 证书（[故障排查](troubleshooting.md#设备无法安装)）。

## 私有网络与公共互联网

### 我应该把 Channel 托管在私有网络还是公共互联网上？

只要测试人员能够访问私有网络，就应把 Channel 托管在**私有网络**上，而不是公共互联网上。开发构建通常包含尚未发布的功能和符号；让 Channel 远离公共互联网可以消除公开暴露，同时无需任何鉴权代码、令牌或预签名 Worker——只要那四个静态文件即可（[第 1 层：零代码静态托管](self-hosting.md#第-1-层零代码静态托管)）。

有两种零代码的私有网络方案能满足 iOS 严格的 TLS 规则：

- **覆盖网络隧道：** **Tailscale Serve**（`https://<machine>.<tailnet>.ts.net/...`，自动提供 Let's Encrypt HTTPS），或 **WireGuard / Surge Ponte** 搭配你自己的域名和通过 ACME **DNS-01** 签发的 Let's Encrypt 证书——只要隧道处于连接状态，就能从任何地方访问。
- **办公室或家庭 Wi-Fi（局域网）：** 通过本地 DNS 或分离式 DNS（split-horizon），将你自己的域名（`ota.example.com`）指向一台使用 ACME **DNS-01** Let's Encrypt 证书的内网主机——连接该 Wi-Fi 的设备可直接安装，**无需 VPN App，也无需自定义根 CA**。

请避免使用纯 `http://`、裸局域网 IP 地址或自签名证书（除非在每台测试设备上都手动安装了私有根 CA 并授予完全信任）：iOS 系统安装器会依据系统信任存储强制执行 App Transport Security，并忽略 `Info.plist` 中的例外设置。

只有当外部测试人员无法加入你的私有网络或 tailnet 时，才使用公共托管——[Capability URL](self-hosting.md#秘密路径capability-url) 或[动态预签名服务](self-hosting.md#第-2-层动态预签名服务)。

### 如果我的 Channel 只能在内网访问，离开内网用蜂窝网络打开 App 时会发生什么？

什么都不会出问题，也不会弹出错误提示。自动检查使用临时的、无缓存的请求，`requestTimeout` 很短（默认 `4` 秒），并会静默吞掉网络错误。Host App 在离开内网时一切照常，下次在你的私有网络或隧道中回到前台时，会自动获取更新。

## 日常工作流

### 在 Xcode 中调试时，更新提示会打扰我吗？

不会。`allowsAutomaticChecksInDebugBuilds` 默认为 `false`（[`Configuration`](client-sdk.md#configuration)），因此 `Debug` 运行会跳过前台自动提示。如果你想测试 **Feed**，或切换回最新发布的 `-O` 构建，随时可以打开 **开发版更新** 并轻点 **立即检查**。

### 轻点“稍后”之后，如何让更新提示重新出现？

轻点 **稍后** 只会针对那个特定的 `build` 编号抑制自动提示（按 Channel 和 Bundle ID 分别记录）。发布较新的构建会自动再次提示；如果想立即重新提示或安装同一个构建，请打开 **开发版更新** 并轻点 **重置已忽略更新** 或 **更新**（[更新提醒从未出现](troubleshooting.md#更新提醒从未出现)）。
