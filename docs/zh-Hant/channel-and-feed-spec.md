# 靜態 Feed 與 Channel 規格

**Channel** 是位於同一個 HTTPS 位置的目錄，裡面只有四個靜態檔案。整個協定就只有這樣：不需要任何動態應用程式，任何靜態託管服務都能用，Host App 只要讀取一個很小的 JSON 檔案，就能判斷是否有更新。

本章寫給使用 `iosparkle` 工具發佈、或自行撰寫發佈工具的人，說明這份約定。具規範性、可獨立閱讀的版本——包含 JSON Schema、完整的測試向量與驗證檢查清單——請見 [`docs/agent/channel-spec.md`](../agent/channel-spec.md)。兩者描述的是同一個協定；有疑問時，以該檔案為準。

## Channel 目錄

```text
https://ota.example.com/my-app-dev/
├── feed.json         the Feed: what the current build is
├── manifest.plist    how iOS installs it
├── app-118.ipa       the package itself
└── index.html        first-time install page
```

| 檔案 | 用途 | 每次發佈是否取代 |
| --- | --- | --- |
| `feed.json` | **Feed**，一份 v1 JSON 文件，內含目前組建的中繼資料。 | 是 |
| `manifest.plist` | 安裝用的 manifest，iOS 會讀取它來找到並驗證安裝套件。 | 是 |
| `app-<build>.ipa` | 安裝套件本身，以其組建編號命名。 | 否——新組建會產生新檔案 |
| `index.html` | 登陸頁，用來從 Safari 安裝第一個組建。 | 是 |

### 命名與保留

安裝套件命名為 `app-<build>.ipa`，其中 `<build>` 是安裝套件的 `CFBundleVersion`：`app-118.ipa`。同一個組建的檔名永遠不變，該檔名下的內容也永遠不變。這一點同時帶來兩個好處：

- 裝置以 `Range` 請求續傳中斷的下載時，一定會從相同的位元組接續。
- 這個檔案可以永久快取（`Cache-Control: public, max-age=31536000, immutable`）。

每次發佈都會保留新的安裝套件，以及你選擇保留的舊安裝套件；`iosparkle publish` 預設保留兩個（`--keep-builds <N>`），並刪除更舊的 `app-<digits>.ipa` 檔案。目錄中其他名稱的檔案則不會被更動。

### 不可分割的發佈

Feed 絕對不能指向尚未存在的檔案。做法有二：把 Channel 寫入暫存目錄，再以單次重新命名切換上線；或依照以下順序上傳：先安裝套件，接著 `manifest.plist`，再來 `feed.json`，最後 `index.html`。`iosparkle publish` 在使用 `--out` 與 `--ssh` 時，都會先暫存再重新命名。

### 定址

Host App 設定的是 Channel URL（結尾有沒有斜線都可以），並讀取 `<channel URL>feed.json`。URL 中請不要包含查詢字串和片段；若想讓 Channel 不易被找到，受支援的做法是使用秘密路徑前綴（請見[自架與私有 Channel](self-hosting.md)）。

## `feed.json` v1

最精簡的 Feed 包含四個必填欄位：

```json
{
  "schemaVersion": 1,
  "bundleId": "com.example.myapp.dev",
  "version": "1.4.0",
  "build": 118
}
```

所有選填欄位，再加上一個讀取端會忽略的未知鍵：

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

### 欄位

| 欄位 | 型別 | 必填 | 意義 |
| --- | --- | --- | --- |
| `schemaVersion` | integer | **是** | `1`。讀取端遇到更大的數字時，會忽略該 Feed 而不是失敗：它是為較新的協定撰寫的。 |
| `bundleId` | string | **是** | 安裝套件的 `CFBundleIdentifier`。Host App 會忽略 `bundleId` 與自身不符的 Feed，避免兩個 App 或變體之間互相收到對方的更新。 |
| `version` | string | **是** | 安裝套件的 `CFBundleShortVersionString`，顯示給使用者看。從不拿來比較。 |
| `build` | integer | **是** | 安裝套件的 `CFBundleVersion`，`>= 1`。若且唯若 `build` 大於執行中 App 的組建編號，才算有更新。 |
| `manifestURL` | string | 否 | manifest 的絕對 `https` URL。靜態 Channel 應省略此欄位，此時 `manifest.plist` 就放在 Feed 旁邊。私有 Channel 會將它設為短效連結。 |
| `publishedAt` | string | 否 | ISO 8601 時間戳記，例如 `2026-12-05T09:30:00Z`。 |
| `commit` | string | 否 | 原始碼修訂版本。會顯示前七個字元。 |
| `minimumOSVersion` | string | 否 | 以點分隔的版本號，例如 `17.0`。低於此版本的裝置永遠不會收到這次更新。 |
| `releaseNotes` | string | 否 | 純文字。標記語法一律不會被轉譯。 |
| `sizeBytes` | integer | 否 | 安裝套件大小，以位元組為單位。 |
| `sha256` | string | 否 | 64 個小寫十六進位字元：整個安裝套件的 SHA-256。 |

### 容易出錯的規則

- **整數必須是整數字面值。** `118` 會被接受；`118.0`、`118e0` 和 `"118"` 則會同時被 Host App 與 `iosparkle` 工具拒絕。
- **選填欄位要嘛不出現，要嘛以正確的型別出現。** `null` 不是任何欄位的有效值；`"commit": null` 會讓 Feed 格式錯誤。
- `manifestURL` 必須是含主機名稱的 `https`。`http://` 屬於格式錯誤，相對路徑也是。
- `sha256` 必須是小寫。大寫十六進位屬於格式錯誤。
- `publishedAt` 的格式為 `YYYY-MM-DDThh:mm:ss`，可選擇加上小數部分，後接 `Z` 或 `±hh:mm`。
- `minimumOSVersion` 必須是以點分隔的整數。其他任何形式，例如 `17..0`，都會讓該組建無法安裝。
- 任何位置的未知鍵都會被忽略，因此之後的次要版本可以新增欄位，而不會破壞既有的讀取端。

違反任一格式規則的 Feed，並不會變成使用者看得到的錯誤：Host App 會忽略它，並維持先前已知的資訊。`iosparkle next-build` 與 `iosparkle verify` 則會以非零狀態碼結束，這正是它們應該放進發佈流程的原因。

## `manifest.plist`

manifest 是 Apple 無線安裝格式所要求的文件。以下是 `iosparkle` 工具產生的完整結構：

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

| 鍵 | 值 |
| --- | --- |
| `items[0].assets[0].kind` | 一律為 `software-package`。 |
| `items[0].assets[0].url` | 安裝套件的絕對 `https` URL。 |
| `items[0].metadata.bundle-identifier` | 必須等於 Feed 中的 `bundleId`。iOS 依此比對已安裝的 App，更新才能就地取代 App 並保留其資料。 |
| `items[0].metadata.bundle-version` | Feed 中的 `version`。 |
| `items[0].metadata.kind` | 一律為 `software`。 |
| `items[0].metadata.platform-identifier` | 一律為 `com.apple.platform.iphoneos`。 |
| `items[0].metadata.title` | 顯示在 iOS 的安裝對話框中。 |

這些值是 XML 文字，因此要做實體跳脫：`&` → `&amp;`、`<` → `&lt;`、`>` → `&gt;`、`"` → `&quot;`、`'` → `&apos;`，而且要先處理 `&`。這是 manifest 中對安裝套件 URL 套用的唯一一種跳脫；在這裡它不會經過 URL 編碼。

### 為什麼這裡沒有 `md5` 或 `sha256`

- `md5` 已被 Apple 棄用，只要有 SHA-256 值就會被忽略。
- 資源項目上的單一值 `sha256` 直到 iOS 26.0 才納入 Apple 的 manifest 規格；無法指望 iOS 16 到 iOS 25 會遵循它。
- 兩者都不是保護裝置的機制。解開安裝套件後，不論 manifest 寫了什麼，iOS 都會驗證安裝套件的程式碼簽署與佈建描述檔。

發佈端的完整性檢查改放在 Feed 中：`sha256` 與 `sizeBytes` 描述整個安裝套件，`iosparkle verify` 會拿它們與 Channel 實際提供的內容比對。

## 安裝連結

Host App 會開啟以下 URL 來開始安裝：

```text
itms-services://?action=download-manifest&url=<encoded manifest URL>
```

iOS 會將 `url` 參數解碼一次，再取得解碼後的結果。因此，編碼後的值就是完整的 manifest URL，其中**除了 RFC 3986 非保留字元以外，每個位元組都經過百分比編碼**：`A-Z a-z 0-9 - . _ ~`。

由於整個 URL 都以這種方式編碼，manifest URL 中原本已編碼的部分會再被編碼一次——也就是所謂的*雙重編碼*。SigV4 Credential 中的 `%2F` 會變成 `%252F`；`&` 變成 `%26`；`+` 變成 `%2B`；`=` 變成 `%3D`。只要解碼一次，就能逐位元組還原原始 URL，其中的簽章或權杖也會完整保留。

另一種做法的失敗方式很容易被忽略。如果 `&`、`=` 和 `+` 沒有編碼——Swift 的 `CharacterSet.urlQueryAllowed` 正是如此，因為它描述的是整個查詢字串，而不是單一值——外層剖析器就會在第一個 `&` 處結束 `url` 參數。iOS 請求的是被截斷的 manifest URL，來源伺服器則回應 `403`。

### 測試向量

以下是參考向量；每個編碼器都必須完全重現它們。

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

### 參考實作

Swift——逐位元組精確，也是 iOSparkle 本身使用的演算法：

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

JavaScript 與 TypeScript：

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

POSIX shell，只使用 `printf`、`od`、`tr` 和 `awk`：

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

Safari 只能透過 `itms-services://` 連結安裝 App，所以登陸頁存在的目的就是提供這個連結。頁面會顯示標題、版本、bundle ID 與版本說明，並內嵌 Channel URL 的 QR Code，讓裝置可以用「相機」App 開啟。在 HTML 中，連結裡 `url=` 前面的字面 `&` 要寫成 `&amp;`：

```html
<a href="itms-services://?action=download-manifest&amp;url=https%3A%2F%2Fota.example.com%2Fmy-app-dev%2Fmanifest.plist">Install</a>
```

## 來源伺服器必須回傳的內容

這些檔案是靜態的，但有幾個回應標頭也是約定的一部分。取得 manifest 與安裝套件的是系統安裝程式——而不是 Host App——它不會附帶任何自訂標頭，也不接受任何憑證例外。

| 檔案 | `Content-Type` | `Cache-Control` | 其他要求 |
| --- | --- | --- | --- |
| `feed.json` | `application/json; charset=utf-8` | `no-store` | — |
| `manifest.plist` | `text/xml` | `no-store` | 以 `200` 回應；不要重新導向。 |
| `app-<build>.ipa` | `application/octet-stream` | `public, max-age=31536000, immutable` | 精確的 `Content-Length`、`Accept-Ranges: bytes` 並支援 `206` 回應，且不做動態壓縮。 |
| `index.html` | `text/html; charset=utf-8` | `no-cache` | — |

一切都必須使用 HTTPS，並搭配受公開信任的憑證。[自架與私有 Channel](self-hosting.md) 說明了每個回應標頭為何重要、如何設定常見的託管服務，以及如何執行私有 Channel。

## 檢查已發佈的 Channel

`iosparkle verify` 會讀取 Feed、取得它指向的 manifest、檢查 manifest 是否與 Feed 一致，接著串流讀取安裝套件，並比對其大小與 SHA-256：

```sh
iosparkle verify --channel-url https://ota.example.com/my-app-dev --ipa MyAppDev.ipa
```

它只使用 `GET`，因此不論是靜態的安裝套件 URL，還是預先簽署的安裝套件 URL 都適用。所有選項請見 [CLI 與 App Store Audit](cli-and-audit.md)。
