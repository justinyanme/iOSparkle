import CoreImage
import Foundation

enum OTAManifest {
    static func render(ipa: IPA, url: URL) -> Data {
        Data("""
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
                  <key>url</key><string>\(escapeMarkup(url.absoluteString))</string>
                </dict>
              </array>
              <key>metadata</key>
              <dict>
                <key>bundle-identifier</key><string>\(escapeMarkup(ipa.bundleId))</string>
                <key>bundle-version</key><string>\(escapeMarkup(ipa.version))</string>
                <key>kind</key><string>software</string>
                <key>platform-identifier</key><string>com.apple.platform.iphoneos</string>
                <key>title</key><string>\(escapeMarkup(ipa.title))</string>
              </dict>
            </dict>
          </array>
        </dict>
        </plist>

        """.utf8)
    }

    static func ipaURL(from data: Data, matching feed: FeedV1) throws -> URL {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: data, format: &format)
        } catch {
            throw CLIError("manifest.plist is not a valid XML property list.")
        }
        guard format == .xml,
              let root = plist as? [String: Any], let items = root["items"] as? [[String: Any]],
              let item = items.first, let metadata = item["metadata"] as? [String: Any] else {
            throw CLIError("manifest.plist requires an XML property list with items[0].metadata.")
        }
        guard let bundleId = metadata["bundle-identifier"] as? String, bundleId == feed.bundleId else {
            throw CLIError("manifest.plist bundle-identifier does not match feed.json bundleId '\(feed.bundleId)'.")
        }
        guard let bundleVersion = metadata["bundle-version"] as? String,
              bundleVersion == feed.version || bundleVersion == String(feed.build) else {
            throw CLIError("manifest.plist bundle-version does not match the Feed version or build.")
        }
        guard let assets = item["assets"] as? [[String: Any]], let asset = assets.first,
              asset["kind"] as? String == "software-package",
              let value = asset["url"] as? String, let url = httpsURL(value) else {
            throw CLIError("manifest.plist requires a software-package asset with an absolute HTTPS IPA URL.")
        }
        return url
    }
}

struct FeedDocument: Encodable {
    let schemaVersion = 1
    let bundleId: String
    let version: String
    let build: Int
    let manifestURL: URL?
    let publishedAt: String
    let minimumOSVersion: String?
    let sizeBytes: Int64
    let sha256: String
    let commit: String?
    let releaseNotes: String?

    init(ipa: IPA, fingerprint: IPAFingerprint, manifestURL: URL?, commit: String?, notes: String?, date: Date) {
        bundleId = ipa.bundleId
        version = ipa.version
        build = ipa.build
        self.manifestURL = manifestURL
        publishedAt = date.ISO8601Format()
        minimumOSVersion = ipa.minimumOSVersion
        sizeBytes = fingerprint.sizeBytes
        sha256 = fingerprint.sha256
        self.commit = commit
        releaseNotes = notes
    }
}

enum InstallPage {
    static func render(ipa: IPA, feed: FeedDocument, channel: URL, manifest: URL) throws -> String {
        let title = escapeMarkup(ipa.title)
        let installURL = escapeMarkup(ITMSURLBuilder.installURL(for: manifest.absoluteString))
        let size = ByteCountFormatter.string(fromByteCount: feed.sizeBytes, countStyle: .file)
        let commit = feed.commit.map { "<dt>Commit</dt><dd>\(escapeMarkup(String($0.prefix(8))))</dd>" } ?? ""
        let notes = feed.releaseNotes.map { "<section><h2>Release notes</h2><p class=\"notes\">\(escapeMarkup($0))</p></section>" } ?? ""
        let qr = try qrCode(channel.absoluteString)
        return """
        <!doctype html>
        <html lang="en">
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <title>\(title)</title>
        <style>
          :root { color-scheme: light dark; --bg: #ececea; --card: #fcfcfb; --ink: #202023; --muted: #535358; --accent: #985a0b; --button-ink: #fff; }
          @media (prefers-color-scheme: dark) {
            :root { --bg: #111113; --card: #1c1c1f; --ink: #f4f4f2; --muted: #b4b4b9; --accent: #f1c177; --button-ink: #111113; }
          }
          * { box-sizing: border-box; }
          body { margin: 0; padding: clamp(1rem, 6vw, 4rem); background: var(--bg); color: var(--ink); font: 1rem/1.5 -apple-system, "SF Pro Text", system-ui, sans-serif; }
          main { max-width: 46rem; margin: auto; background: var(--card); padding: clamp(1.25rem, 5vw, 3rem); border-radius: 1rem; }
          h1, h2 { line-height: 1.15; overflow-wrap: anywhere; }
          h1 { margin: 0 0 .25rem; font-size: clamp(2rem, 7vw, 3.5rem); }
          h2 { font-size: 1.125rem; }
          .bundle, dt, figcaption { color: var(--muted); }
          .bundle, dd { font-family: "SF Mono", ui-monospace, monospace; overflow-wrap: anywhere; }
          .bundle { margin-top: 0; }
          .release { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 1.5rem; }
          dl { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: .3rem 1rem; }
          dd, figure { margin: 0; }
          a { display: inline-block; padding: .65rem 1.25rem; color: var(--button-ink); background: var(--accent); border-radius: .5rem; font-weight: 650; text-decoration: none; }
          a:focus-visible { outline: 2px solid var(--accent); outline-offset: 4px; }
          figure { text-align: center; font-size: .875rem; }
          svg { display: block; width: min(11rem, 100%); height: auto; margin: 0 auto .5rem; }
          section { margin-top: 2rem; }
          .notes { white-space: pre-wrap; overflow-wrap: anywhere; }
        </style>
        <main>
          <h1>\(title)</h1>
          <p class="bundle">\(escapeMarkup(ipa.bundleId))</p>
          <div class="release">
            <div>
              <dl>
                <dt>Version</dt><dd>\(escapeMarkup(ipa.version)) (\(ipa.build))</dd>
                <dt>Size</dt><dd>\(escapeMarkup(size))</dd>
                <dt>Published</dt><dd><time datetime="\(feed.publishedAt)">\(feed.publishedAt)</time></dd>
                \(commit)
              </dl>
              <a href="\(installURL)">Install</a>
            </div>
            <figure>\(qr)<figcaption>Scan with iPhone Camera</figcaption></figure>
          </div>
          \(notes)
        </main>
        <script>
        document.querySelectorAll('time[datetime]').forEach(function (el) {
          var d = new Date(el.getAttribute('datetime'));
          if (Number.isNaN(d.getTime())) return;
          var p = function (n) { return String(n).padStart(2, '0'); };
          el.title = el.textContent;
          el.textContent = d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) +
            ' ' + p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
        });
        </script>
        </html>

        """
    }

    private static func qrCode(_ value: String) throws -> String {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw CLIError("Core Image QR generation is unavailable.") }
        filter.setValue(Data(value.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage, !image.extent.isEmpty, !image.extent.isInfinite else {
            throw CLIError("Could not encode the Channel URL as a QR code.")
        }
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        CIContext().render(image, toBitmap: &pixels, rowBytes: width, bounds: image.extent, format: .L8, colorSpace: nil)

        // The bitmap has a bottom-left origin. SVG uses a top-left origin.
        var path = ""
        for y in 0..<height {
            for x in 0..<width where pixels[(height - 1 - y) * width + x] < 128 {
                path += "M\(x) \(y)h1v1h-1z"
            }
        }
        guard !path.isEmpty, pixels.contains(where: { $0 >= 128 }) else {
            throw CLIError("Core Image did not render a QR code.")
        }
        // Leave a light quiet zone around the modules regardless of page color scheme.
        return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="-4 -4 \(width + 8) \(height + 8)" role="img" aria-label="Channel QR code" shape-rendering="crispEdges"><rect x="-4" y="-4" width="\(width + 8)" height="\(height + 8)" fill="#fff"/><path fill="#000" d="\(path)"/></svg>
        """
    }
}

private func escapeMarkup(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&apos;")
}
