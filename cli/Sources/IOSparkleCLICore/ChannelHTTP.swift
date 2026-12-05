import Foundation

struct NextBuildResult: Encodable {
    let status = "ok"
    let channelURL: URL
    let currentBuild: Int
    let nextBuild: Int
}

struct VerifyResult: Encodable {
    let status = "ok"
    let channelURL: URL
    let bundleId: String
    let version: String
    let build: Int
    let sizeBytes: Int64
    let sha256: String
}

struct ChannelHTTP {
    private let session: URLSession
    private let headers: [(String, String)]
    private let timeout: TimeInterval

    init(options: Options, configuration: URLSessionConfiguration) throws {
        if let value = options["--timeout"] {
            guard let seconds = TimeInterval(value), seconds.isFinite, seconds > 0 else {
                throw UsageError("--timeout must be a positive number of seconds.")
            }
            timeout = seconds
        } else {
            timeout = 10
        }
        headers = try options.all("--header").map { header in
            guard let colon = header.firstIndex(of: ":"),
                  header[..<colon].wholeMatch(of: #/[A-Za-z0-9!#$%&'*+.^_`|~-]+/#) != nil,
                  !header.contains(where: { $0.isNewline || $0 == "\0" })
            else { throw UsageError("--header must have the form 'Key: Value'.") }
            return (String(header[..<colon]), header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }

    func nextBuild(channel: ChannelURL) async throws -> NextBuildResult {
        let (data, status) = try await fetch(channel.file("feed.json"), label: "feed.json", isFeed: true)
        let current: Int
        switch status {
        case 404: current = 0
        case 200: current = try decodeFeed(data).build
        default: throw httpFailure("feed.json", status: status)
        }
        guard current < Int.max else { throw CLIError("The Feed build has reached the largest supported integer.") }
        return NextBuildResult(channelURL: channel.url, currentBuild: current, nextBuild: current + 1)
    }

    func verify(channel: ChannelURL, localIPA: String?) async throws -> VerifyResult {
        let (feedData, feedStatus) = try await fetch(channel.file("feed.json"), label: "feed.json", isFeed: true)
        guard feedStatus == 200 else { throw httpFailure("feed.json", status: feedStatus) }
        let feed = try decodeFeed(feedData)
        guard let manifestURL = feed.resolvedManifestURL(relativeTo: channel.url) else {
            throw CLIError("The Feed has no resolvable manifest URL.")
        }
        let (manifestData, manifestStatus) = try await fetch(manifestURL, label: "manifest.plist")
        guard manifestStatus == 200 else { throw httpFailure("manifest.plist", status: manifestStatus) }
        let ipaURL = try OTAManifest.ipaURL(from: manifestData, matching: feed)
        let downloaded = try await downloadIPA(ipaURL, expectedSize: feed.sizeBytes)
        if let expected = feed.sha256, expected != downloaded.sha256 {
            throw CLIError("IPA SHA-256 mismatch with feed.json. Expected \(expected), got \(downloaded.sha256).")
        }
        if let localIPA {
            let local = try IPAFingerprint.read(URL(fileURLWithPath: localIPA))
            guard local == downloaded else {
                throw CLIError("Downloaded IPA does not match --ipa '\(localIPA)' (byte count or SHA-256 differs).")
            }
        }
        return VerifyResult(
            channelURL: channel.url, bundleId: feed.bundleId, version: feed.version, build: feed.build,
            sizeBytes: downloaded.sizeBytes, sha256: downloaded.sha256
        )
    }

    private func request(_ url: URL, isFeed: Bool = false) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        if isFeed {
            for (name, value) in headers { request.addValue(value, forHTTPHeaderField: name) }
        }
        return request
    }

    private func fetch(_ url: URL, label: String, isFeed: Bool = false) async throws -> (Data, Int) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request(url, isFeed: isFeed))
        } catch {
            throw CLIError("Could not fetch \(label): \(error.localizedDescription)")
        }
        guard let response = response as? HTTPURLResponse else {
            throw CLIError("Expected an HTTP response for \(label).")
        }
        return (data, response.statusCode)
    }

    private func downloadIPA(_ url: URL, expectedSize: Int64?) async throws -> IPAFingerprint {
        var request = request(url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        do {
            // SigV4 presigns the GET method. Stream the whole object for the digest.
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let response = response as? HTTPURLResponse else {
                throw CLIError("Expected an HTTP response for the IPA.")
            }
            guard response.statusCode == 200 else { throw httpFailure("IPA", status: response.statusCode) }
            guard let length = response.value(forHTTPHeaderField: "Content-Length"),
                  let contentLength = Int64(length), contentLength > 0 else {
                throw CLIError("IPA response requires a positive Content-Length.")
            }
            if let expectedSize, contentLength != expectedSize {
                throw CLIError("IPA size mismatch. feed.json specifies \(expectedSize) bytes, Content-Length is \(contentLength).")
            }

            var hasher = IPAFingerprint.Hasher()
            var chunk = Data()
            chunk.reserveCapacity(64 * 1024)
            for try await byte in bytes {
                chunk.append(byte)
                if chunk.count == 64 * 1024 {
                    hasher.update(chunk)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            hasher.update(chunk)
            let fingerprint = hasher.finalize()
            guard fingerprint.sizeBytes == contentLength else {
                throw CLIError("IPA size mismatch. Content-Length is \(contentLength), received \(fingerprint.sizeBytes) bytes.")
            }
            return fingerprint
        } catch let error as CLIError {
            throw error
        } catch {
            throw CLIError("Could not download the IPA: \(error.localizedDescription)")
        }
    }

    private func decodeFeed(_ data: Data) throws -> FeedV1 {
        do {
            return try FeedV1.decode(from: data)
        } catch {
            throw CLIError("Invalid feed.json: \(error)")
        }
    }

    private func httpFailure(_ label: String, status: Int) -> CLIError {
        CLIError("\(label) returned HTTP \(status).")
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
