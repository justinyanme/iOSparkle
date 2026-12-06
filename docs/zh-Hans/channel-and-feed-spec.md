# 静态 Feed 与 Channel 规范

**Channel** 是位于同一个 HTTPS 位置的目录，里面只有四个静态文件。整个协议就是这样：不需要任何动态应用，任何静态托管都能用，Host App 只需读取一个很小的 JSON 文件就能判断是否有更新。

本章面向使用 `iosparkle` 工具发布、或自行编写发布工具的人，讲解这份约定。规范性的、自成一体的版本——包含 JSON Schema、完整的测试向量和验证清单——见 [`docs/agent/channel-spec.md`](../agent/channel-spec.md)。两者描述的是同一个协议；有疑问时，以该文件为准。

## Channel 目录

```text
https://ota.example.com/my-app-dev/
├── feed.json         the Feed: what the current build is
├── manifest.plist    how iOS installs it
├── app-118.ipa       the package itself
└── index.html        first-time install page
```

| 文件 | 用途 | 每次发布是否替换 |
| --- | --- | --- |
| `feed.json` | **Feed**，一份 v1 JSON 文档，包含当前构建的元数据。 | 是 |
| `manifest.plist` | 安装 manifest，iOS 读取它来定位并校验安装包。 | 是 |
| `app-<build>.ipa` | 安装包，以其构建号命名。 | 否——新构建会生成新文件 |
| `index.html` | 落地页，用于在 Safari 中安装第一个构建。 | 是 |

### 命名与保留

安装包名为 `app-<build>.ipa`，其中 `<build>` 是安装包的 `CFBundleVersion`：`app-118.ipa`。同一个构建的文件名永远不变，该文件名下的内容也永远不变。这一点同时带来两个好处：

- 设备通过 `Range` 请求续传中断的下载时，总是从相同的字节继续。
- 该文件可以永久缓存（`Cache-Control: public, max-age=31536000, immutable`）。

每次发布都会保留新的安装包以及你选择保留的旧安装包；`iosparkle publish` 默认保留两个（`--keep-builds <N>`），并删除更早的 `app-<digits>.ipa` 文件。目录中其他名称的文件不会被改动。

### 原子发布

Feed 绝不能指向一个尚不存在的文件。要么把 Channel 写入一个暂存目录，再通过一次重命名切换上线；要么按以下顺序上传：先安装包，再 `manifest.plist`，再 `feed.json`，最后 `index.html`。`iosparkle publish` 在使用 `--out` 和 `--ssh` 时都会先暂存再重命名。

### 寻址

Host App 配置的是 Channel URL（末尾带不带斜杠均可），并读取 `<channel URL>feed.json`。URL 中不要包含查询字符串和片段；如果想让 Channel 难以被找到，受支持的做法是使用秘密路径前缀（见[自托管与私有 Channel](self-hosting.md)）。

## `feed.json` v1

最简的 Feed 包含四个必填字段：

```json
{
  "schemaVersion": 1,
  "bundleId": "com.example.myapp.dev",
  "version": "1.4.0",
  "build": 118
}
```

所有可选字段，外加一个读取方会忽略的未知键：

```json
{
  "schemaVersion": 1,
  "bundleId": "com.example.myapp.dev",
  "version": "1.4.0",
  "build": 118,
  "manifestURL": "https://ota.example.com/my-app-dev/manifest.plist",
  "publishedAt": "2026-12-05T09:30:00.125Z",
  "commit": "79806e2e",
  "minimumOSVersion": "17.0",
  "releaseNotes": "Plain-text summary",
  "sizeBytes": 25629710,
  "sha256": "350930f5c6afe8738841fef0da90d968309033bcb5fb7e584bb96620e5df5a48",
  "futureHint": "ignored"
}
```

### 字段

| 字段 | 类型 | 必填 | 含义 |
| --- | --- | --- | --- |
| `schemaVersion` | integer | **是** | `1`。读取方遇到更大的数字时会忽略该 Feed，而不是报错：它是为更新的协议编写的。 |
| `bundleId` | string | **是** | 安装包的 `CFBundleIdentifier`。Host App 会忽略 `bundleId` 与自身不符的 Feed，以免两个 App 或变体之间串更新。 |
| `version` | string | **是** | 安装包的 `CFBundleShortVersionString`，展示给用户。从不参与比较。 |
| `build` | integer | **是** | 安装包的 `CFBundleVersion`，`>= 1`。当且仅当 `build` 大于正在运行的 App 的构建号时，才存在更新。 |
| `manifestURL` | string | 否 | manifest 的绝对 `https` URL。静态 Channel 应省略它，此时 `manifest.plist` 就在 Feed 旁边。私有 Channel 会将其设为一个短时效链接。 |
| `publishedAt` | string | 否 | ISO 8601 时间戳，例如 `2026-12-05T09:30:00Z`。 |
| `commit` | string | 否 | 源码修订版本。显示前七个字符。 |
| `minimumOSVersion` | string | 否 | 以点分隔的版本号，例如 `17.0`。低于该版本的设备永远不会收到此更新。 |
| `releaseNotes` | string | 否 | 纯文本。标记永远不会被渲染。 |
| `sizeBytes` | integer | 否 | 安装包大小，以字节为单位。 |
| `sha256` | string | 否 | 64 个小写十六进制字符：整个安装包的 SHA-256。 |

### 容易出错的规则

- **整数必须是整数字面量。** `118` 会被接受；`118.0`、`118e0` 和 `"118"` 则会被 Host App 和 `iosparkle` 工具同时拒绝。
- **可选字段要么不出现，要么以正确的类型出现。** `null` 不是任何字段的合法值；`"commit": null` 会使 Feed 格式错误。
- `manifestURL` 必须是带主机名的 `https`。`http://` 属于格式错误，相对路径也是。
- `sha256` 必须小写。大写十六进制属于格式错误。
- `publishedAt` 的格式为 `YYYY-MM-DDThh:mm:ss`，可带小数部分，后接 `Z` 或 `±hh:mm`。
- `minimumOSVersion` 必须是以点分隔的整数。其他任何形式，例如 `17..0`，都会导致该构建无法安装。
- 任何位置的未知键都会被忽略，因此后续的次版本可以新增字段，而不会破坏现有的读取方。

违反某条格式规则的 Feed 并不会表现为用户可见的错误：Host App 会忽略它，并保留之前已知的信息。而 `iosparkle next-build` 和 `iosparkle verify` 会以非零状态退出，这正是它们应当放进发布流水线的原因。

## `manifest.plist`

manifest 是 Apple 无线安装格式所要求的文档。以下是 `iosparkle` 工具生成的完整结构：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key><string>software-package</string>
          <key>url</key><string>https://ota.example.com/my-app-dev/app-118.ipa</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key><string>com.example.myapp.dev</string>
        <key>bundle-version</key><string>1.4.0</string>
        <key>kind</key><string>software</string>
        <key>platform-identifier</key><string>com.apple.platform.iphoneos</string>
        <key>title</key><string>MyApp Dev</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
```

| 键 | 值 |
| --- | --- |
| `items[0].assets[0].kind` | 固定为 `software-package`。 |
| `items[0].assets[0].url` | 安装包的绝对 `https` URL。 |
| `items[0].metadata.bundle-identifier` | 必须等于 Feed 中的 `bundleId`。iOS 据此匹配已安装的 App，这样更新才能原地替换 App 并保留其数据。 |
| `items[0].metadata.bundle-version` | Feed 中的 `version`。 |
| `items[0].metadata.kind` | 固定为 `software`。 |
| `items[0].metadata.platform-identifier` | 固定为 `com.apple.platform.iphoneos`。 |
| `items[0].metadata.title` | 显示在 iOS 安装对话框中。 |

这些值是 XML 文本，因此要做实体转义：`&` → `&amp;`、`<` → `&lt;`、`>` → `&gt;`、`"` → `&quot;`、`'` → `&apos;`，并且先处理 `&`。这是 manifest 中对安装包 URL 施加的唯一一种转义；在这里它不做 URL 编码。

### 为什么这里没有 `md5` 或 `sha256`

- `md5` 已被 Apple 弃用，只要存在 SHA-256 值就会被忽略。
- 资源条目上的单值 `sha256` 直到 iOS 26.0 才进入 Apple 的 manifest 规范；无法指望 iOS 16 到 iOS 25 会遵循它。
- 两者都不是保护设备的手段。解包之后，无论 manifest 怎么写，iOS 都会校验安装包的代码签名和描述文件。

发布方的完整性校验改为放在 Feed 中：`sha256` 和 `sizeBytes` 描述整个安装包，`iosparkle verify` 会将它们与 Channel 实际提供的内容进行比对。

## 安装链接

Host App 通过打开以下 URL 开始安装：

```text
itms-services://?action=download-manifest&url=<encoded manifest URL>
```

iOS 会对 `url` 参数解码一次，然后获取解码结果。因此，编码后的值是完整的 manifest URL，其中**除 RFC 3986 非保留字符外的每个字节都经过百分号编码**：`A-Z a-z 0-9 - . _ ~`。

由于整个 URL 都按这种方式编码，manifest URL 中原本已编码的部分会被再编码一次——这就是所谓的*双重编码*。SigV4 凭证中的 `%2F` 变成 `%252F`；`&` 变成 `%26`；`+` 变成 `%2B`；`=` 变成 `%3D`。解码一次即可逐字节还原原始 URL，其中的签名或令牌也得以完好保留。

另一种做法的失败方式很容易被忽视。如果 `&`、`=` 和 `+` 不加编码——Swift 的 `CharacterSet.urlQueryAllowed` 正是这么做的，因为它描述的是整个查询字符串，而不是单个值——外层解析器就会在第一个 `&` 处截断 `url` 参数。iOS 请求的是一个被截断的 manifest URL，源站则返回 `403`。

### 测试向量

以下是参考向量；每个编码器都必须精确复现它们。

```json
[
  {
    "manifestURL": "https://ota.example.com/my-app-dev/manifest.plist",
    "encodedURL": "https%3A%2F%2Fota.example.com%2Fmy-app-dev%2Fmanifest.plist",
    "itmsURL": "itms-services://?action=download-manifest&url=https%3A%2F%2Fota.example.com%2Fmy-app-dev%2Fmanifest.plist"
  },
  {
    "manifestURL": "https://s3.ota.example.com/channels/my%20app/manifest.plist?X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20261205%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Signature=deadbeef&token=a+b=c%2Fd",
    "encodedURL": "https%3A%2F%2Fs3.ota.example.com%2Fchannels%2Fmy%2520app%2Fmanifest.plist%3FX-Amz-Credential%3DAKIAIOSFODNN7EXAMPLE%252F20261205%252Fus-east-1%252Fs3%252Faws4_request%26X-Amz-Signature%3Ddeadbeef%26token%3Da%2Bb%3Dc%252Fd",
    "itmsURL": "itms-services://?action=download-manifest&url=https%3A%2F%2Fs3.ota.example.com%2Fchannels%2Fmy%2520app%2Fmanifest.plist%3FX-Amz-Credential%3DAKIAIOSFODNN7EXAMPLE%252F20261205%252Fus-east-1%252Fs3%252Faws4_request%26X-Amz-Signature%3Ddeadbeef%26token%3Da%2Bb%3Dc%252Fd"
  },
  {
    "manifestURL": "https://r2.ota.example.com/channels/my app/manifest.plist?X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20261205%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Signature=deadbeef&token=a+b=c%2Fd&label=release%20candidate",
    "encodedURL": "https%3A%2F%2Fr2.ota.example.com%2Fchannels%2Fmy%20app%2Fmanifest.plist%3FX-Amz-Credential%3DAKIAIOSFODNN7EXAMPLE%252F20261205%252Fus-east-1%252Fs3%252Faws4_request%26X-Amz-Signature%3Ddeadbeef%26token%3Da%2Bb%3Dc%252Fd%26label%3Drelease%2520candidate",
    "itmsURL": "itms-services://?action=download-manifest&url=https%3A%2F%2Fr2.ota.example.com%2Fchannels%2Fmy%20app%2Fmanifest.plist%3FX-Amz-Credential%3DAKIAIOSFODNN7EXAMPLE%252F20261205%252Fus-east-1%252Fs3%252Faws4_request%26X-Amz-Signature%3Ddeadbeef%26token%3Da%2Bb%3Dc%252Fd%26label%3Drelease%2520candidate"
  },
  {
    "manifestURL": "https://ota.example.com/Az09-._~/café/清單.plist?extras=!$'()*+#preview",
    "encodedURL": "https%3A%2F%2Fota.example.com%2FAz09-._~%2Fcafe%CC%81%2F%E6%B8%85%E5%96%AE.plist%3Fextras%3D%21%24%27%28%29%2A%2B%23preview",
    "itmsURL": "itms-services://?action=download-manifest&url=https%3A%2F%2Fota.example.com%2FAz09-._~%2Fcafe%CC%81%2F%E6%B8%85%E5%96%AE.plist%3Fextras%3D%21%24%27%28%29%2A%2B%23preview"
  }
]
```

### 参考实现

Swift——逐字节精确，也是 iOSparkle 自身使用的算法：

```swift
import Foundation

/// Percent-encodes every UTF-8 byte except the RFC 3986 `unreserved` set.
func percentEncode(_ value: String) -> String {
    let hex = Array("0123456789ABCDEF".utf8)
    var encoded: [UInt8] = []
    encoded.reserveCapacity(value.utf8.count)
    for byte in value.utf8 {
        switch byte {
        case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x2E, 0x5F, 0x7E:  // A-Z a-z 0-9 - . _ ~
            encoded.append(byte)
        default:
            encoded.append(0x25)  // %
            encoded.append(hex[Int(byte >> 4)])
            encoded.append(hex[Int(byte & 0x0F)])
        }
    }
    return String(decoding: encoded, as: UTF8.self)
}

func installURL(for manifestURL: String) -> String {
    "itms-services://?action=download-manifest&url=\(percentEncode(manifestURL))"
}
```

Python：

```python
from urllib.parse import quote

def percent_encode(value: str) -> str:
    """Percent-encode every UTF-8 byte except RFC 3986 unreserved characters."""
    return quote(value, safe="")  # the default safe="/" would leave slashes bare

def install_url(manifest_url: str) -> str:
    return f"itms-services://?action=download-manifest&url={percent_encode(manifest_url)}"
```

JavaScript 和 TypeScript：

```ts
/** Percent-encode every UTF-8 byte except RFC 3986 unreserved characters. */
function percentEncode(value: string): string {
  return encodeURIComponent(value).replace(/[!'()*]/g, (c) =>
    "%" + c.charCodeAt(0).toString(16).toUpperCase()
  );
}

function installURL(manifestURL: string): string {
  return `itms-services://?action=download-manifest&url=${percentEncode(manifestURL)}`;
}
```

POSIX shell，仅使用 `printf`、`od`、`tr` 和 `awk`：

```sh
# POSIX sh. percent_encode "<manifest url>" prints the encoded value.
percent_encode() {
  printf '%s' "$1" \
    | LC_ALL=C od -An -v -tx1 \
    | LC_ALL=C tr -s ' \n' '\n\n' \
    | LC_ALL=C awk 'NF == 0 { next }
      {
        h = tolower($1) ""              # compare as text, not as a number
        if ((h >= "30" && h <= "39") || (h >= "41" && h <= "5a") || (h >= "61" && h <= "7a") ||
            h == "2d" || h == "2e" || h == "5f" || h == "7e") {
          n = index("0123456789abcdef", substr(h, 1, 1)) - 1
          n = n * 16 + index("0123456789abcdef", substr(h, 2, 1)) - 1
          printf "%c", n
        } else {
          printf "%%%s", toupper(h)
        }
      }'
}

install_url() {
  printf 'itms-services://?action=download-manifest&url=%s\n' "$(percent_encode "$1")"
}
```

## `index.html`

Safari 只能通过 `itms-services://` 链接安装 App，因此落地页的存在就是为了提供这样一个链接。它展示标题、版本、bundle ID 和发布说明，并内嵌一个 Channel URL 的二维码，方便设备用“相机”App 打开。在 HTML 中，链接里 `url=` 之前的字面 `&` 要写成 `&amp;`：

```html
<a href="itms-services://?action=download-manifest&amp;url=https%3A%2F%2Fota.example.com%2Fmy-app-dev%2Fmanifest.plist">Install</a>
```

## 源站必须返回的内容

这些文件是静态的，但有几个响应头也属于约定的一部分。获取 manifest 和安装包的是系统安装程序——而不是 Host App——它不会附带任何自定义请求头，也不接受任何证书例外。

| 文件 | `Content-Type` | `Cache-Control` | 其他要求 |
| --- | --- | --- | --- |
| `feed.json` | `application/json; charset=utf-8` | `no-store` | — |
| `manifest.plist` | `text/xml` | `no-store` | 以 `200` 返回；不要重定向。 |
| `app-<build>.ipa` | `application/octet-stream` | `public, max-age=31536000, immutable` | 精确的 `Content-Length`、`Accept-Ranges: bytes` 并支持 `206` 响应，且不做动态压缩。 |
| `index.html` | `text/html; charset=utf-8` | `no-cache` | — |

所有内容都必须走 HTTPS，并使用受公众信任的证书。[自托管与私有 Channel](self-hosting.md) 解释了每个响应头为何重要、如何配置常见的托管服务，以及如何运行私有 Channel。

## 检查已发布的 Channel

`iosparkle verify` 会读取 Feed，获取其指向的 manifest，检查 manifest 与 Feed 是否一致，然后流式读取安装包，并比对其大小和 SHA-256：

```sh
iosparkle verify --channel-url https://ota.example.com/my-app-dev --ipa MyAppDev.ipa
```

它只使用 `GET`，因此既适用于静态安装包 URL，也适用于预签名的安装包 URL。所有选项见 [CLI 与 App Store Audit](cli-and-audit.md)。
