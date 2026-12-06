# 自托管与私有 Channel

任何能通过 HTTPS 提供四个静态文件的主机都可以充当 Channel。本章介绍这样的主机必须返回什么、三种完全无需代码即可让 Channel 保持私有的方式、一种可撤销访问权限的动态方案，以及五种注定失败的配置。

## 为什么系统安装器会限制私有托管

一次更新并不是一次下载。它由两个不同的进程发出三个请求，其中只有第一个由你掌控：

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

系统安装器运行在自己的沙盒中。它**不会**携带 Host App 的任何请求头或 Cookie，不与 Safari 或网页视图共享会话，会忽略 Host App 的 App Transport Security 例外配置，并且只信任系统信任存储中的证书。它也拒绝从设备本身获取内容，因此 `127.0.0.1` 和 `localhost` 永远无法使用。

所以，身份验证只能放在两个地方：由 Host App 发出的 Feed 请求；以及由系统安装器直接获取、不附带任何凭据的 URL 本身。下文的一切都由此推导而来。

## 必需的响应头

| 文件 | 状态码 | `Content-Type` | `Cache-Control` | 其他要求 |
| --- | --- | --- | --- | --- |
| `feed.json` | `200` | `application/json; charset=utf-8` | `no-store` | — |
| `manifest.plist` | `200` | `text/xml` | `no-store` | 直接返回该文档，不要重定向。 |
| `app-<build>.ipa` | `200`，`Range` 请求则为 `206` | `application/octet-stream` | `public, max-age=31536000, immutable` | 准确的 `Content-Length`、`Accept-Ranges: bytes`，且不对响应体做任何转换。 |
| `index.html` | `200` | `text/html; charset=utf-8` | `no-cache` | — |

每一项为何重要：

- **Feed 和 manifest 使用 `Cache-Control: no-store`。** 被缓存的 Feed 会遮蔽你刚刚发布的构建，被缓存的 manifest 则可能指向一个已被删除的安装包。Host App 自身会请求不走缓存的获取，但中间的 CDN 并不知道这一点。
- **manifest 使用 `text/xml`。** 系统安装器会将 manifest 解析为 XML 属性列表。任何其他类型都超出了文档约定的范围；而如果主机返回的是一个 HTML 页面（例如登录页），则会直接失败。
- **安装包需要准确的 `Content-Length` 和 `Accept-Ranges: bytes`。** 系统安装器根据 `Content-Length` 显示下载进度，并通过 `Range` 请求续传中断的下载。省略长度或忽略范围请求的主机会让这两者同时失效。支持字节范围意味着对 `Range: bytes=…` 返回 `206 Partial Content` 以及 `Content-Range` 响应头。
- **不对安装包做任何转换。** 动态 gzip 或 Brotli 会对每个请求重新压缩响应体，使 `Content-Length` 失去意义；分块传输编码则干脆去掉了长度。两者都与断点续传不兼容。安装包的文件名是不可变的，因此永久缓存它既安全又值得推荐。

这四个文件都必须通过 HTTPS 提供，并使用 iOS 默认信任的 CA（例如 Let's Encrypt）签发的证书。要求 TLS 1.2 或更高版本，并支持前向保密。

### 检查主机

`iosparkle verify` 会检查 Feed、manifest、安装包大小与 SHA-256 是否一致。它不检查 MIME 类型或缓存响应头，因此每台主机都需要手动确认一次：

```sh
BASE=https://ota.example.com/my-app-dev
curl -sS -o /dev/null -D - "$BASE/feed.json"            # 200 · application/json · Cache-Control: no-store
curl -sS -o /dev/null -D - "$BASE/manifest.plist"       # 200 · text/xml · Cache-Control: no-store
curl -sS -o /dev/null -D - -r 0-0 "$BASE/app-118.ipa"   # 206 · application/octet-stream · Accept-Ranges: bytes
```

最后一条命令只请求一个字节，因此它还会在 `Content-Range` 中显示安装包的完整大小。

### nginx

许多静态主机并不认识这两种扩展名，所以要显式映射。空的 `types { }` 块会让该 location 忽略全局 MIME 表，之后由 `default_type` 决定类型。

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

nginx 会自动为静态文件添加 `Accept-Ranges: bytes` 并返回文件的真实长度，因此安装包无需其他配置。`.ipa` location 中的 `gzip off` 会覆盖全局的 `gzip on`。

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

### 对象存储与 CDN

S3、Cloudflare R2 以及位于它们前面的 CDN，对静态对象都满足长度与范围请求的要求。上传时为每个对象设置两项元数据即可，无需其他操作：

| 对象 | `Content-Type` | `Cache-Control` |
| --- | --- | --- |
| `feed.json` | `application/json` | `no-store` |
| `manifest.plist` | `text/xml` | `no-store` |
| `app-<build>.ipa` | `application/octet-stream` | `public, max-age=31536000, immutable` |
| `index.html` | `text/html` | `no-cache` |

对安装包关闭存储桶自身的压缩。常见 CDN 默认的可压缩内容类型列表不包含 `application/octet-stream`，这也是要把它准确标注为该类型的又一个理由。

## 第 1 层：零代码静态托管

以下三种方式无需编写任何代码，就能让 Channel 只供你自己使用。每种方式提供的都是普通的四文件目录。**托管在私有网络上（下面的前两种方式）是推荐的默认做法**：它让开发构建远离公共互联网，且无需任何身份验证代码；不在该网络中时，自动检查会静默超时（默认 `4s`），不会显示错误。只有当测试者无法加入共享的私有网络时，才使用公开的秘密路径 URL。

### Tailscale Serve

Tailscale Serve 会在你的 tailnet 上发布一个目录或本地端口，并使用自动为你签发和续期的 Let's Encrypt 证书。只有你 tailnet 中的设备才能访问它。

```sh
tailscale serve --bg /var/www/ota        # a directory
tailscale serve --bg 8080                # or a port your static host listens on
```

此时 Channel 为 `https://<machine>.<tailnet>.ts.net/my-app-dev/`。要求：

- tailnet 已启用 MagicDNS 和 HTTPS；iPhone 上的 Tailscale App 已连接。
- 在那台机器上运行 `iosparkle publish --out /var/www/ota/my-app-dev`，或在构建机器上使用 `--ssh <user>@<machine>:/var/www/ota/my-app-dev`。

该证书对任何客户端都有效，但主机名会被公开记录在证书透明度（Certificate Transparency）日志中；内容本身仍只能在 tailnet 内访问。Serve 内置的文件服务会从主机的 MIME 数据库获取内容类型，因此请运行上面的三项检查；如果 `.ipa` 不是 `application/octet-stream`，就在前面加一层 nginx 或 Caddy，并让 `tailscale serve` 指向它的端口。

### 在私有局域网或隧道中使用自有域名与 DNS-01 证书

当 Channel 必须以你自己的域名部署在内部网络中时——无论是普通的办公室/家庭 Wi-Fi 局域网（由本地 DNS 或分离式 DNS 将 `ota.example.com` 解析到内网主机），还是 WireGuard 或 Surge Ponte 之类的隧道——即使没有任何端口对互联网开放，证书仍必须是公开受信任的。处于 **DNS-01** 模式的 ACME 客户端通过 DNS TXT 记录而非入站 HTTP 请求来证明对域名的控制权，因此 80 和 443 端口永远无需对外可达；它获得的证书（默认来自 Let's Encrypt）与其他证书一样受 iOS 信任，在局域网中既不需要 VPN App，也不需要自定义根 CA。裸局域网 IP 地址和普通的 `http://` 永远无法用于系统安装器。使用带 Cloudflare DNS 模块的 Caddy，只需几行即可实现：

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

certbot（`certonly --dns-cloudflare`）、acme.sh（`--dns`）和 lego 搭配 nginx 时也以同样方式工作。iPhone 通过本地 Wi-Fi 的 DNS 或隧道解析 `ota.example.com`，因此请配置该 DNS 为这个域名返回解析结果；系统安装器使用的是同一个系统解析器。一个很好的初步测试是在设备上用 Safari 打开：如果它能打开 Feed URL，系统安装器也能。

### 秘密路径（Capability URL）

当测试者无法加入私有网络时，最简单的做法是使用一个无法被猜到的 URL，而不是身份验证。在路径中放入一个 256 位的密钥：

```sh
SECRET=$(openssl rand -hex 32)       # 64 hex characters
# Channel: https://ota.example.com/<SECRET>/my-app-dev/
```

任何静态主机都可以：绑定自定义域名的 R2 或 S3 存储桶、Cloudflare Pages、一台 nginx 主机。规则如下：

- 禁用目录列表，以免密钥从上级页面被枚举出来。
- 发送 `X-Robots-Tag: noindex` 和 `Referrer-Policy: no-referrer`，并且不要让该 URL 出现在公开仓库和共享日志中。
- 要撤销访问权限，就发布到新的前缀，并发布一个指向它的新 Host App 构建。
- 描述文件仍是最终的硬性关卡：即使拿到 URL，安装包也只能安装在描述文件所列出的设备上。

这种方式永不过期，无需代码，是测试者无法加入共享私有网络或 tailnet 时最简单的选择。

## 第 2 层：动态预签名服务

当需要在不重新构建 App 的情况下按人撤销访问权限时，就保护 Host App 发出的那一个请求，并交给系统安装器无法猜测且短期有效的 URL：

1. Host App 通过 `Configuration.feedHeaders`，在每个 Feed 请求中发送 `Authorization: Bearer <token>`。
2. Channel 前面的一个小型网关校验令牌，并返回 Feed，其中的 `manifestURL` 自带凭据：一个过期时间和一个 HMAC 签名。
3. 当系统安装器在不带任何请求头的情况下获取该 `manifestURL` 时，网关对其进行校验，生成 `manifest.plist`，并在其中放入一个新签发的、有效期一小时的安装包 URL。
4. 安装包存放在私有存储桶中，只能通过该预签名 URL 访问。

网关除了自身的密钥外不保存任何状态。Feed 和安装包的存储方式与静态 Channel 完全相同。

### 适用于 Cloudflare Workers 的完整预签名服务

这个 Worker 没有任何依赖，逻辑约六十行，并能在 `strict` 模式的 TypeScript 配合 `@cloudflare/workers-types` 下通过类型检查。它绑定到 Channel 的主机名，从私有 R2 存储桶读取 `iosparkle publish --out` 生成的 Feed，并自行签发 SigV4 预签名安装包 URL。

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

用常规命令发布，然后将输出上传到私有存储桶中该 Channel 的键前缀下：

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

S3 凭据是一个 R2 API 令牌，在 *R2 ▸ Manage R2 API Tokens* 下创建。两个密钥用 `openssl rand -hex 32` 生成。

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

关于这种方案需要了解的事项：

- **有效期。** manifest 链接的有效期为一小时。它必须长于从 Feed 刷新到用户点按 **更新** 之间的最长间隔；这远远超过通常的几秒钟。安装包 URL 从 iOS 请求 manifest 的那一刻起有效一小时。
- **为什么在请求 manifest 时才预签名。** SigV4 预签名 URL 最多七天后过期（`X-Amz-Expires` ≤ `604800`）。写进静态 `manifest.plist` 的预签名 URL 就是一颗定时炸弹：一周没有发布之后，每台设备都会以 `403` 失败。在请求 manifest 时才签发的 URL，有效期永远只需覆盖一次下载。
- **R2 主机。** 预签名 URL 使用 `<ACCOUNT_ID>.r2.cloudflarestorage.com`。R2 自定义域名不会校验 SigV4 参数。
- **仅限 `GET`。** SigV4 签名绑定到某一个 HTTP 方法。`iosparkle verify` 使用 `GET`，所以没问题；而用 `HEAD` 探测预签名 URL 的监控程序会得到 `403 SignatureDoesNotMatch`。
- **首次安装。** Safari 无法发送 Bearer 令牌，而 Worker 在这两个路由之外一律返回 `404`。请从 Xcode 安装第一个构建；此后 App 会自行更新。对于这样的 Channel，“开发版更新”界面中的 **打开频道页面** 按钮没有内容可以显示。
- **其他运行时。** 该 Worker 只依赖标准 Web API（`Request`、`Response`、`crypto.subtle`），因此同样的函数可以在 Deno、Node 和大多数边缘平台上运行；在 S3 上，将 `S3_REGION` 设为存储桶所在区域，将 `S3_ENDPOINT` 设为其区域主机。

## 五种注定失败的配置

以下每一种都会在系统安装器阶段失败。它们都不会在 Host App 中产生任何错误，这正是它们难以诊断的原因。

1. **用宽松的字符集编码 manifest URL。** 未转义的 `&`、`=` 和 `+` 会让 manifest URL 在第一个 `&` 处被截断；被网关当作空格读取的 `+` 会破坏令牌。Swift 的 `CharacterSet.urlQueryAllowed` 恰好就会这样。请使用只保留 `A-Z a-z 0-9 - . _ ~` 的编码器（[静态 Feed 与 Channel 规范](channel-and-feed-spec.md)）。
2. **把预签名安装包 URL 存进静态 manifest。** 它会过期（最多一周），之后在下一次发布之前没有任何设备能够更新。请在请求 manifest 时签发安装包 URL。
3. **指望系统安装器继承 Host App 的身份验证。** 请求头、Cookie、`NSAppTransportSecurity` 例外，或被 App 信任的自签名证书：这些都到不了安装器。用请求头保护 Feed；其余一切用 URL 和公开受信任的证书来保护。
4. **用 `HEAD` 探测预签名安装包 URL。** HTTP 方法是签名的一部分；得到的响应是 `403`。请使用 `GET`，或者像 `iosparkle verify` 和上文的检查那样使用带范围的 `GET`。
5. **原地覆盖固定名称的 `app.ipa`。** 用 `Range` 续传中断下载的设备会收到来自两个不同构建的字节，安装会因校验和或归档错误而失败。请以新的 `app-<build>.ipa` 名称发布，并保留之前的文件。

## 如何选择

| 场景 | 方案 |
| --- | --- |
| 个人设备或内部团队（推荐的默认做法） | [Tailscale Serve](#tailscale-serve) 或[在私有局域网或隧道中使用自有域名](#在私有局域网或隧道中使用自有域名与-dns-01-证书) |
| 无法访问私有网络的外部测试者，无需代码 | [秘密路径（Capability URL）](#秘密路径capability-url) |
| 无需重新构建即可撤销某位测试者的访问权限；安装包放在私有存储桶中 | [动态预签名服务](#第-2-层动态预签名服务) |
| 公开测试分发 | 任何返回[必需的响应头](#必需的响应头)的静态主机 |
