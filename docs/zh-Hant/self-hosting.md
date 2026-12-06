# 自架與私有 Channel

任何能透過 HTTPS 提供四個靜態檔案的主機，都可以作為 Channel。本章說明這類主機必須回傳哪些內容、三種完全不必寫程式碼就能讓 Channel 保持私有的做法、一種可撤銷存取權的動態模式，以及五種注定失敗的設定。

## 為什麼系統安裝程式會限制私有託管

一次更新並不是單一下載。它是由兩個不同的處理程序發出的三個請求，而其中只有第一個由你掌控：

```text
Host App (its own HTTP client; can send headers)      GET  <channel>/feed.json
        |
        |  the user taps Update; the Host App opens
        |  itms-services://?action=download-manifest&url=<encoded manifest URL>
        v
iOS system installer (a separate process)
        GET  <manifest URL>          manifest.plist
        GET  <package URL>, with Range requests to resume   app-<build>.ipa
```

系統安裝程式在自己的沙箱中執行。它**不會**帶上 Host App 的任何標頭或 Cookie，不與 Safari 或網頁視圖共用工作階段，會忽略 Host App 的 App Transport Security 例外設定，而且只信任系統信任儲存區中的憑證。它也拒絕從裝置本身擷取內容，因此 `127.0.0.1` 與 `localhost` 永遠無法使用。

所以，身分驗證只能放在兩個地方：由 Host App 發出的 Feed 請求；以及系統安裝程式直接擷取、不附帶任何認證資訊的 URL 本身。以下所有內容都由此而來。

## 必要的回應標頭

| 檔案 | 狀態碼 | `Content-Type` | `Cache-Control` | 其他要求 |
| --- | --- | --- | --- | --- |
| `feed.json` | `200` | `application/json; charset=utf-8` | `no-store` | — |
| `manifest.plist` | `200` | `text/xml` | `no-store` | 直接回傳該文件，不要重新導向。 |
| `app-<build>.ipa` | `200`，`Range` 請求則為 `206` | `application/octet-stream` | `public, max-age=31536000, immutable` | 精確的 `Content-Length`、`Accept-Ranges: bytes`，且不對回應主體做任何轉換。 |
| `index.html` | `200` | `text/html; charset=utf-8` | `no-cache` | — |

每一項為何重要：

- **Feed 與 manifest 使用 `Cache-Control: no-store`。** 被快取的 Feed 會遮住你剛發佈的組建，被快取的 manifest 則可能指向已被移除的安裝套件。Host App 本身會要求不經快取的擷取，但位於中間的 CDN 並不知道這件事。
- **manifest 使用 `text/xml`。** 系統安裝程式會將 manifest 解析為 XML 屬性列表。任何其他類型都超出文件所約定的範圍；而主機若改為回傳 HTML 頁面（例如登入頁面），則會直接失敗。
- **安裝套件需要精確的 `Content-Length` 與 `Accept-Ranges: bytes`。** 系統安裝程式依據 `Content-Length` 顯示下載進度，並以 `Range` 請求續傳中斷的下載。省略長度或忽略範圍請求的主機，會讓這兩者同時失效。支援位元組範圍，代表要以 `206 Partial Content` 搭配 `Content-Range` 標頭回應 `Range: bytes=…`。
- **不對安裝套件做任何轉換。** 動態 gzip 或 Brotli 會針對每個請求重新壓縮回應主體，使 `Content-Length` 失去意義；分塊傳輸編碼則直接拿掉長度。兩者都與續傳下載不相容。安裝套件的檔名不會變動，因此永久快取既安全，也值得鼓勵。

這四個檔案都必須透過 HTTPS 提供，並使用 iOS 預設信任的 CA（例如 Let's Encrypt）所核發的憑證。必須使用 TLS 1.2 以上版本，並支援前向保密。

### 檢查主機

`iosparkle verify` 會檢查 Feed、manifest、安裝套件大小與 SHA-256 是否一致。它不會檢查 MIME 類型或快取標頭，因此每台主機都要自行確認一次：

```sh
BASE=https://ota.example.com/my-app-dev
curl -sS -o /dev/null -D - "$BASE/feed.json"            # 200 · application/json · Cache-Control: no-store
curl -sS -o /dev/null -D - "$BASE/manifest.plist"       # 200 · text/xml · Cache-Control: no-store
curl -sS -o /dev/null -D - -r 0-0 "$BASE/app-118.ipa"   # 206 · application/octet-stream · Accept-Ranges: bytes
```

最後一個指令只請求一個位元組，因此也會在 `Content-Range` 中顯示安裝套件的完整大小。

### nginx

許多靜態主機並不認得這兩種副檔名，所以要明確對應。空的 `types { }` 區塊會讓該 location 忽略全域 MIME 表，之後由 `default_type` 決定類型。

```nginx
server {
    listen 443 ssl;
    server_name ota.example.com;
    ssl_certificate     /etc/letsencrypt/live/ota.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/ota.example.com/privkey.pem;
    root /var/www/ota;

    location ~ \.json$  { types { } default_type application/json;         add_header Cache-Control "no-store" always; }
    location ~ \.plist$ { types { } default_type text/xml;                 add_header Cache-Control "no-store" always; }
    location ~ \.ipa$   { types { } default_type application/octet-stream; add_header Cache-Control "public, max-age=31536000, immutable" always; gzip off; }
    location ~ \.html$  { types { } default_type text/html;                add_header Cache-Control "no-cache" always; }
}
```

nginx 會自動為靜態檔案加上 `Accept-Ranges: bytes`，並回傳檔案的實際長度，因此安裝套件不需要其他設定。`.ipa` location 中的 `gzip off` 會覆寫全域的 `gzip on`。

### Caddy

```caddyfile
ota.example.com {
    root * /var/www/ota
    @plist path *.plist
    header @plist Content-Type "text/xml"
    header @plist Cache-Control "no-store"
    @feed path */feed.json
    header @feed Cache-Control "no-store"
    @ipa path *.ipa
    header @ipa Content-Type "application/octet-stream"
    header @ipa Cache-Control "public, max-age=31536000, immutable"
    file_server
}
```

### 物件儲存與 CDN

S3、Cloudflare R2，以及架在它們前面的 CDN，對靜態物件都能滿足長度與範圍請求的要求。上傳時為每個物件設定兩項中繼資料即可，不需要其他動作：

| 物件 | `Content-Type` | `Cache-Control` |
| --- | --- | --- |
| `feed.json` | `application/json` | `no-store` |
| `manifest.plist` | `text/xml` | `no-store` |
| `app-<build>.ipa` | `application/octet-stream` | `public, max-age=31536000, immutable` |
| `index.html` | `text/html` | `no-cache` |

請為安裝套件關閉儲存貯體本身的壓縮功能。常見 CDN 預設的可壓縮內容類型清單並不包含 `application/octet-stream`，這也是要將它精確標示為此類型的另一個理由。

## 第 1 層：零程式碼靜態託管

以下三種做法不必撰寫任何程式碼，就能讓 Channel 只供你自己使用。每一種提供的都是一般的四檔案目錄。**託管在私有網路上（下方前兩種做法）是建議的預設方式**：開發組建不會暴露在公共網際網路上，也不需要任何身分驗證程式碼；不在該網路內時，自動檢查會靜默逾時（預設 `4s`），不會顯示錯誤。只有在測試人員無法加入共用的私有網路時，才使用公開的秘密路徑 URL。

### Tailscale Serve

Tailscale Serve 會在你的 tailnet 上發佈一個目錄或本機連接埠，並使用自動為你核發與續期的 Let's Encrypt 憑證。只有你 tailnet 中的裝置才能連線。

```sh
tailscale serve --bg /var/www/ota        # a directory
tailscale serve --bg 8080                # or a port your static host listens on
```

此時 Channel 為 `https://<machine>.<tailnet>.ts.net/my-app-dev/`。需求如下：

- tailnet 已啟用 MagicDNS 與 HTTPS；iPhone 上的 Tailscale App 已連線。
- 在那台機器上執行 `iosparkle publish --out /var/www/ota/my-app-dev`，或從組建機器使用 `--ssh <user>@<machine>:/var/www/ota/my-app-dev`。

此憑證對任何用戶端都有效，但主機名稱會公開記錄在憑證透明度（Certificate Transparency）日誌中；內容本身仍只能在 tailnet 內存取。Serve 內建的檔案服務會從主機的 MIME 資料庫取得內容類型，因此請執行上方的三項檢查；如果 `.ipa` 不是 `application/octet-stream`，就在前面加上 nginx 或 Caddy，並讓 `tailscale serve` 指向它的連接埠。

### 在私有區域網路或通道上使用自有網域與 DNS-01 憑證

當 Channel 必須以你自己的網域放在內部網路上時——不論是一般的辦公室／家用 Wi-Fi 區域網路（由本機 DNS 或分割式 DNS 將 `ota.example.com` 解析到內部主機），還是 WireGuard 或 Surge Ponte 之類的通道——即使沒有任何連接埠對網際網路開放，憑證仍必須受到公開信任。以 **DNS-01** 模式運作的 ACME 用戶端，是透過 DNS TXT 記錄而非傳入的 HTTP 請求來證明你擁有該名稱的控制權，因此 80 與 443 連接埠永遠不需要對外開放；它取得的憑證（預設來自 Let's Encrypt）與其他憑證一樣受到 iOS 信任，在區域網路上既不需要 VPN App，也不需要自訂根 CA。直接使用區域網路 IP 位址或一般的 `http://`，系統安裝程式永遠無法運作。搭配 Cloudflare DNS 模組的 Caddy 只要幾行就能做到：

```caddyfile
ota.example.com {
    tls {
        dns cloudflare {env.CF_API_TOKEN}
    }
    root * /var/www/ota
    @plist path *.plist
    header @plist Content-Type "text/xml"
    header @plist Cache-Control "no-store"
    @feed path */feed.json
    header @feed Cache-Control "no-store"
    @ipa path *.ipa
    header @ipa Content-Type "application/octet-stream"
    header @ipa Cache-Control "public, max-age=31536000, immutable"
    file_server
}
```

certbot（`certonly --dns-cloudflare`）、acme.sh（`--dns`）與 lego 搭配 nginx 時也以相同方式運作。iPhone 會透過本機 Wi-Fi 的 DNS 或通道解析 `ota.example.com`，因此請設定該 DNS 回應這個名稱；系統安裝程式使用的是同一個系統解析器。很好的第一步測試是在裝置上使用 Safari：只要它能開啟 Feed URL，系統安裝程式也能。

### 秘密路徑（Capability URL）

當測試人員無法加入私有網路時，最簡單的做法是使用無法猜到的 URL，而不是身分驗證。在路徑中放入一個 256 位元的密鑰：

```sh
SECRET=$(openssl rand -hex 32)       # 64 hex characters
# Channel: https://ota.example.com/<SECRET>/my-app-dev/
```

任何靜態主機都可以：綁定自訂網域的 R2 或 S3 儲存貯體、Cloudflare Pages、一台 nginx 主機。規則如下：

- 停用目錄列表，避免密鑰從上層頁面被列舉出來。
- 傳送 `X-Robots-Tag: noindex` 與 `Referrer-Policy: no-referrer`，並且不要讓該 URL 出現在公開儲存庫與共用日誌中。
- 若要撤銷存取權，就發佈到新的字首，並推出一個指向該處的新 Host App 組建。
- 佈建描述檔仍是最後一道硬性關卡：即使取得 URL，安裝套件也只能安裝在佈建描述檔所列的裝置上。

這種做法永不過期、不需要程式碼，是測試人員無法加入共用私有網路或 tailnet 時最簡單的選擇。

## 第 2 層：動態預先簽署服務

當你需要在不重新組建 App 的情況下逐人撤銷存取權時，就保護 Host App 發出的那一個請求，並交給系統安裝程式無法猜測且短期有效的 URL：

1. Host App 透過 `Configuration.feedHeaders`，在每個 Feed 請求中傳送 `Authorization: Bearer <token>`。
2. Channel 前方的小型閘道會驗證權杖，並回傳 Feed，其中的 `manifestURL` 自帶認證資訊：一個到期時間與一個 HMAC 簽章。
3. 當系統安裝程式在不帶任何標頭的情況下擷取該 `manifestURL` 時，閘道會驗證它、產生 `manifest.plist`，並在其中放入一個剛核發、效期一小時的安裝套件 URL。
4. 安裝套件存放在私有儲存貯體中，只能透過該預先簽署 URL 存取。

閘道除了自身的密鑰之外不保存任何狀態。Feed 與安裝套件的儲存方式和靜態 Channel 完全相同。

### 適用於 Cloudflare Workers 的完整預先簽署服務

這個 Worker 沒有任何相依套件，邏輯約六十行，並可在 `strict` 模式的 TypeScript 搭配 `@cloudflare/workers-types` 下通過型別檢查。它綁定到 Channel 的主機名稱，從私有 R2 儲存貯體讀取 `iosparkle publish --out` 產生的 Feed，並自行核發 SigV4 預先簽署的安裝套件 URL。

```ts
// iOSparkle private Channel: a stateless presigner (Cloudflare Workers, zero dependencies).
// Publish with `iosparkle publish --channel-url https://ota.example.com/my-app-dev --out channel`,
// then upload `channel/` into the private bucket under the key prefix `my-app-dev/`.
interface Feed {
  schemaVersion: number;
  bundleId: string;
  version: string;
  build: number;
  manifestURL?: string; // present in what this Worker serves; never usable in what it stores
  [key: string]: unknown; // publishedAt, commit, minimumOSVersion, releaseNotes, sizeBytes, sha256, …
}

interface Env {
  FEED_TOKEN: string; // secret: Bearer token the Host App sends through Configuration.feedHeaders
  SIGNING_SECRET: string; // secret: HMAC-SHA-256 key for short-lived manifest.plist links
  S3_ACCESS_KEY_ID: string; // secret: R2 S3 API token
  S3_SECRET_ACCESS_KEY: string; // secret: R2 S3 API token
  S3_ENDPOINT: string; // var: "https://<ACCOUNT_ID>.r2.cloudflarestorage.com"
  S3_REGION: string; // var: "auto"
  BUCKET_NAME: string; // var: bucket name as the S3 API sees it
  CHANNEL_PATH: string; // var: "/my-app-dev"
  APP_TITLE: string; // var: title shown in the iOS install dialog
  BUCKET: R2Bucket; // binding: private bucket holding my-app-dev/feed.json and my-app-dev/app-<build>.ipa
}

const MANIFEST_TTL_SECONDS = 3600;
const IPA_TTL_SECONDS = 3600;
const encoder = new TextEncoder();
const hmac = (key: BufferSource, text: string) =>
  crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"])
    .then((imported) => crypto.subtle.sign("HMAC", imported, encoder.encode(text)));
const sha256 = (text: string) => crypto.subtle.digest("SHA-256", encoder.encode(text));
const hex = (bytes: ArrayBuffer) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
const escapes: Record<string, string> = { "&": "amp", "<": "lt", ">": "gt", '"': "quot", "'": "apos" };
const xml = (text: string) => text.replace(/[&<>"']/g, (c) => `&${escapes[c]};`);
function equal(a: string, b: string) {
  // Compares every byte; never returns early on the first difference.
  const [x, y] = [encoder.encode(a), encoder.encode(b)];
  let difference = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) difference |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return difference === 0;
}
async function manifestSignature(env: Env, expires: number) {
  return hex(await hmac(encoder.encode(env.SIGNING_SECRET), `${env.CHANNEL_PATH}/manifest.plist|${expires}`));
}

/** A fresh SigV4 GetObject URL, minted only when iOS asks for manifest.plist, so X-Amz-Expires stays short. */
export async function presignedGetObject(env: Env, key: string, ttlSeconds: number, now = new Date()) {
  const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, "");
  const scope = `${amzDate.slice(0, 8)}/${env.S3_REGION}/s3/aws4_request`;
  const query = new URLSearchParams({
    "X-Amz-Algorithm": "AWS4-HMAC-SHA256",
    "X-Amz-Credential": `${env.S3_ACCESS_KEY_ID}/${scope}`,
    "X-Amz-Date": amzDate,
    "X-Amz-Expires": String(ttlSeconds),
    "X-Amz-SignedHeaders": "host",
  });
  const path = `/${env.BUCKET_NAME}/${key.split("/").map(encodeURIComponent).join("/")}`;
  const canonicalRequest = ["GET", path, query.toString(), `host:${new URL(env.S3_ENDPOINT).host}\n`, "host", "UNSIGNED-PAYLOAD"].join("\n");
  let signingKey: ArrayBuffer = await hmac(encoder.encode(`AWS4${env.S3_SECRET_ACCESS_KEY}`), amzDate.slice(0, 8));
  for (const part of [env.S3_REGION, "s3", "aws4_request"]) signingKey = await hmac(signingKey, part);
  const stringToSign = ["AWS4-HMAC-SHA256", amzDate, scope, hex(await sha256(canonicalRequest))].join("\n");
  query.set("X-Amz-Signature", hex(await hmac(signingKey, stringToSign)));
  return `${env.S3_ENDPOINT}${path}?${query}`;
}

function manifest(feed: Feed, ipaURL: string, title: string) {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
  <key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>${xml(ipaURL)}</string></dict></array>
  <key>metadata</key><dict><key>bundle-identifier</key><string>${xml(feed.bundleId)}</string><key>bundle-version</key><string>${xml(feed.version)}</string><key>kind</key><string>software</string><key>platform-identifier</key><string>com.apple.platform.iphoneos</string><key>title</key><string>${xml(title)}</string></dict>
</dict></array></dict></plist>`;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const prefix = env.CHANNEL_PATH.replace(/\/$/, "");
    const noStore = { "Cache-Control": "no-store" };
    const storedFeed = async () => (await env.BUCKET.get(`${prefix.slice(1)}/feed.json`))?.json<Feed>();
    if (url.pathname === `${prefix}/feed.json`) {
      // Stage 1: the Host App's URLSession, which is the only client that can send a header.
      if (!equal(request.headers.get("Authorization") ?? "", `Bearer ${env.FEED_TOKEN}`)) return new Response("Unauthorized", { status: 401, headers: noStore });
      const feed = await storedFeed();
      if (!feed) return new Response("Not found", { status: 404, headers: noStore });
      delete feed.manifestURL; // the stored Feed carries no usable link; this Worker mints a fresh one
      const expires = Math.floor(Date.now() / 1000) + MANIFEST_TTL_SECONDS;
      const signature = await manifestSignature(env, expires);
      return Response.json({ ...feed, manifestURL: `${url.origin}${prefix}/manifest.plist?expires=${expires}&signature=${signature}` }, {
        headers: { ...noStore, "Content-Type": "application/json; charset=utf-8" },
      });
    }
    if (url.pathname === `${prefix}/manifest.plist`) {
      // Stage 2: itunesstored, which sends no headers: the URL itself must be the credential.
      const expires = Number(url.searchParams.get("expires"));
      if (!(expires > Date.now() / 1000) || !equal(url.searchParams.get("signature") ?? "", await manifestSignature(env, expires)))
        return new Response("Forbidden", { status: 403, headers: noStore });
      const feed = await storedFeed();
      if (!feed) return new Response("Not found", { status: 404, headers: noStore });
      // Stage 3: the presigned .ipa URL is created here, one hour at a time — never stored in a file.
      const ipaURL = await presignedGetObject(env, `${prefix.slice(1)}/app-${feed.build}.ipa`, IPA_TTL_SECONDS);
      return new Response(manifest(feed, ipaURL, env.APP_TITLE), { headers: { ...noStore, "Content-Type": "text/xml" } });
    }
    return new Response("Not found", { status: 404, headers: noStore });
  },
};
```

用平常的指令發佈，再將輸出上傳到私有儲存貯體中該 Channel 的金鑰字首下：

```sh
iosparkle publish --ipa MyAppDev.ipa --channel-url https://ota.example.com/my-app-dev --out ./channel
# upload ./channel/* to the bucket as my-app-dev/feed.json, my-app-dev/app-118.ipa, …
iosparkle verify --channel-url https://ota.example.com/my-app-dev --ipa MyAppDev.ipa \
  --header "Authorization: Bearer $FEED_TOKEN"
```

`wrangler.jsonc`：

```jsonc
{
  "name": "iosparkle-channel",
  "main": "src/worker.ts",
  "compatibility_date": "2026-01-01",
  // Bind the Worker to the Channel's hostname so that https://ota.example.com/my-app-dev/* reaches it.
  "r2_buckets": [{ "binding": "BUCKET", "bucket_name": "my-app-private" }],
  "vars": {
    "S3_ENDPOINT": "https://<ACCOUNT_ID>.r2.cloudflarestorage.com",
    "S3_REGION": "auto",
    "BUCKET_NAME": "my-app-private",
    "CHANNEL_PATH": "/my-app-dev",
    "APP_TITLE": "MyApp Dev"
  }
  // Secrets, one `wrangler secret put <NAME>` each:
  //   FEED_TOKEN, SIGNING_SECRET, S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY
}
```

S3 認證資訊是一組 R2 API 權杖，可在 *R2 ▸ Manage R2 API Tokens* 下建立。兩個密鑰請以 `openssl rand -hex 32` 產生。

在 Host App 中：

```swift
#if IOSPARKLE_ENABLED
import iOSparkle

@MainActor
enum Updates {
    static let updater = IOSparkleUpdater(
        channelURL: URL(string: "https://ota.example.com/my-app-dev")!,
        configuration: .init(feedHeaders: ["Authorization": "Bearer <FEED_TOKEN>"])
    )
}
#endif
```

關於這個模式需要知道的事：

- **效期。** manifest 連結的效期為一小時。它必須長於從 Feed 重新整理到使用者點一下 **更新** 之間的最長間隔；這遠超過一般的幾秒鐘。安裝套件 URL 則從 iOS 請求 manifest 的那一刻起有效一小時。
- **為什麼在請求 manifest 時才預先簽署。** SigV4 預先簽署 URL 最多七天就會到期（`X-Amz-Expires` ≤ `604800`）。寫進靜態 `manifest.plist` 的預先簽署 URL 就是一顆定時炸彈：只要一週沒有發佈，每台裝置都會以 `403` 失敗。在請求 manifest 時才核發的 URL，效期永遠只需涵蓋一次下載。
- **R2 主機。** 預先簽署 URL 使用 `<ACCOUNT_ID>.r2.cloudflarestorage.com`。R2 自訂網域不會驗證 SigV4 參數。
- **僅限 `GET`。** SigV4 簽章綁定於單一 HTTP 方法。`iosparkle verify` 使用 `GET`，所以可以正常運作；以 `HEAD` 探測預先簽署 URL 的監控程式則會收到 `403 SignatureDoesNotMatch`。
- **首次安裝。** Safari 無法傳送 Bearer 權杖，而 Worker 在這兩個路由以外一律回應 `404`。請從 Xcode 安裝第一個組建；此後 App 會自行更新。對於這類 Channel，「開發版更新」畫面中的 **開啟頻道頁面** 按鈕沒有內容可顯示。
- **其他執行環境。** 這個 Worker 只需要標準 Web API（`Request`、`Response`、`crypto.subtle`），因此相同的函式也能在 Deno、Node 與大多數邊緣平台上執行；若使用 S3，請將 `S3_REGION` 設為儲存貯體所在的區域，並將 `S3_ENDPOINT` 設為該區域的主機。

## 五種注定失敗的設定

以下每一種都會在系統安裝程式階段失敗。它們都不會在 Host App 中產生任何錯誤，這正是它們難以診斷的原因。

1. **以寬鬆的字元集為 manifest URL 編碼。** 未經跳脫的 `&`、`=` 與 `+` 會讓 manifest URL 在第一個 `&` 處被截斷；被閘道當成空格讀取的 `+` 則會毀損權杖。Swift 的 `CharacterSet.urlQueryAllowed` 正是如此。請使用只保留 `A-Z a-z 0-9 - . _ ~` 的編碼器（[靜態 Feed 與 Channel 規格](channel-and-feed-spec.md)）。
2. **將預先簽署的安裝套件 URL 存進靜態 manifest。** 它會到期（最多一週），之後在下一次發佈前，沒有任何裝置能夠更新。請在請求 manifest 時才核發安裝套件 URL。
3. **期待系統安裝程式沿用 Host App 的身分驗證。** 標頭、Cookie、`NSAppTransportSecurity` 例外，或由 App 信任的自簽憑證：這些都傳不到安裝程式。用標頭保護 Feed；其餘一切則以 URL 與公開信任的憑證來保護。
4. **以 `HEAD` 探測預先簽署的安裝套件 URL。** HTTP 方法是簽章的一部分；得到的回應會是 `403`。請使用 `GET`，或像 `iosparkle verify` 與上方的檢查一樣使用帶範圍的 `GET`。
5. **直接覆寫固定名稱的 `app.ipa`。** 以 `Range` 續傳中斷下載的裝置會收到來自兩個不同組建的位元組，安裝便會因總和檢查碼或封存檔錯誤而失敗。請以新的 `app-<build>.ipa` 名稱發佈，並保留先前的檔案。

## 如何選擇

| 情境 | 做法 |
| --- | --- |
| 個人裝置或內部團隊（建議的預設方式） | [Tailscale Serve](#tailscale-serve) 或[在私有區域網路或通道上使用自有網域](#在私有區域網路或通道上使用自有網域與-dns-01-憑證) |
| 無法存取私有網路的外部測試人員，不需程式碼 | [秘密路徑（Capability URL）](#秘密路徑capability-url) |
| 不必重新組建即可撤銷某位測試人員的存取權；安裝套件放在私有儲存貯體中 | [動態預先簽署服務](#第-2-層動態預先簽署服務) |
| 公開測試發佈 | 任何回傳[必要的回應標頭](#必要的回應標頭)的靜態主機 |
