import Foundation
import Network
import Testing
@testable import IOSparkleCLICore

struct HTTPCommandTests {
    @Test func nextBuildNormalizesTheChannelAndSendsUncachedFeedHeaders() async throws {
        let mock = MockHTTP { request in
            #expect(request.url?.percentEncodedPath == "/a%2Fb/feed.json")
            #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
            #expect(request.timeoutInterval == 4.5)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
            #expect(request.value(forHTTPHeaderField: "X-Channel") == "development")
            return .init(200, body: Self.feed(build: 118))
        }
        let url = mock.url("a%2Fb")
        let result = await mock.run("next-build", channel: url, extra: [
            "--header", "Authorization: Bearer example", "--header", "X-Channel: development",
            "--timeout", "4.5", "--json",
        ])
        let json = try result.requireSuccessJSON()
        #expect(json["currentBuild"] as? Int == 118)
        #expect(json["nextBuild"] as? Int == 119)
        #expect(json["channelURL"] as? String == url + "/")
    }

    @Test func nextBuildTreatsOnlyDirect404AsANewChannel() async throws {
        let mock = MockHTTP { _ in .init(404) }
        let result = await mock.run("next-build")
        #expect(result.exitCode == 0)
        #expect(result.stdout == "1")
        #expect(result.stderr == nil)

        let json = try await mock.run("next-build", extra: ["--json"]).requireSuccessJSON()
        #expect(json["currentBuild"] as? Int == 0)
        #expect(json["nextBuild"] as? Int == 1)
    }

    @Test(arguments: [401, 403, 500, 204, 302])
    func nextBuildRejectsUnexpectedHTTPStatus(status: Int) async throws {
        let mock = MockHTTP { _ in .init(status) }
        let result = await mock.run("next-build", extra: ["--json"])
        try result.expectFailure("HTTP \(status)")
    }

    @Test(arguments: [
        Data("invalid JSON".utf8), Self.feed(build: 0), Self.feed(build: -1),
        Self.feed(build: 1, fields: ["schemaVersion": 2]), Self.feed(build: Int.max),
    ])
    func nextBuildRejectsMalformedOrUnusableFeed(data: Data) async throws {
        let mock = MockHTTP { _ in .init(200, body: data) }
        let result = await mock.run("next-build")
        #expect(result.exitCode != 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr?.isEmpty == false)
    }

    @Test(arguments: [URLError.timedOut, .cannotFindHost, .secureConnectionFailed])
    func nextBuildRejectsNetworkFailure(code: URLError.Code) async throws {
        let mock = MockHTTP { _ in throw URLError(code) }
        try await mock.run("next-build", extra: ["--json"]).expectFailure("Could not fetch feed.json")
    }

    @Test func nextBuildDoesNotFollowALoginRedirectToA404() async throws {
        let server = try await RedirectServer.start()
        defer { server.listener.cancel() }
        let result = await Command.execute([
            "next-build", "--channel-url", "http://localhost:\(server.port)/channel", "--json", "--timeout", "2",
        ])
        try result.expectFailure("HTTP 302")
    }

    @Test func verifyStreamsTheWholeIPAAndUsesFeedHeadersOnly() async throws {
        let payload = Data((0..<180_000).map { UInt8(truncatingIfNeeded: $0) })
        let local = try TestDirectory()
        let ipa = local.url.appendingPathComponent("local.ipa")
        try payload.write(to: ipa)
        let fingerprint = try IPAFingerprint.read(ipa)
        let mock = Self.verificationServer(payload: payload, fingerprint: fingerprint, checkHeaders: true)
        let json = try await mock.run("verify", extra: [
            "--ipa", ipa.path, "--header", "Authorization: Bearer example", "--json",
        ]).requireSuccessJSON()
        #expect(json["sizeBytes"] as? Int == payload.count)
        #expect(json["sha256"] as? String == fingerprint.sha256)
        #expect(json["build"] as? Int == 1)
        #expect(mock.paths == ["/channel/feed.json", "/custom/manifest.plist", "/signed/app.ipa"])
        #expect(mock.methods == ["GET", "GET", "GET"])
    }

    @Test func verifyResolvesDefaultManifestAndAcceptsBuildAsBundleVersion() async throws {
        let payload = Data("IPA bytes".utf8)
        let mock = MockHTTP { request in
            switch request.url?.path {
            case "/channel/feed.json": .init(200, body: Self.feed(build: 1))
            case "/channel/manifest.plist": .init(200, body: try Self.manifest(request: request, version: "1"))
            case "/signed/app.ipa": .init(200, body: payload)
            default: .init(404)
            }
        }
        let result = await mock.run("verify")
        #expect(result.exitCode == 0)
        #expect(result.stdout.contains("Verified com.example.app"))
    }

    @Test(arguments: [
        ("/channel/feed.json", 401, "feed.json"),
        ("/custom/manifest.plist", 404, "manifest.plist"),
        ("/signed/app.ipa", 403, "IPA"),
    ])
    func verifyReportsTheFailingHTTPResource(path: String, status: Int, label: String) async throws {
        let mock = Self.verificationServer(payload: Data("IPA".utf8), override: (path, .init(status)))
        try await mock.run("verify", extra: ["--json"]).expectFailure("\(label) returned HTTP \(status)")
    }

    @Test func verifyRejectsTamperedIPAAndDifferentLocalIPA() async throws {
        let work = try TestDirectory()
        let ipa = work.url.appendingPathComponent("reference.ipa")
        try Data("good".utf8).write(to: ipa)
        let fingerprint = try IPAFingerprint.read(ipa)
        let tampered = Self.verificationServer(payload: Data("evil".utf8), fingerprint: fingerprint)
        try await tampered.run("verify", extra: ["--json"]).expectFailure("SHA-256 mismatch")

        let asset = Self.verificationServer(payload: Data("evil".utf8))
        try await asset.run("verify", extra: ["--ipa", ipa.path, "--json"]).expectFailure("does not match --ipa")
    }

    @Test func verifyRejectsMismatchedBundleIdentifierBeforeIPARequest() async throws {
        let mock = Self.verificationServer(payload: Data("IPA".utf8), bundleId: "com.example.other")
        try await mock.run("verify", extra: ["--json"]).expectFailure("bundle-identifier")
        #expect(mock.paths == ["/channel/feed.json", "/custom/manifest.plist"])
    }

    @Test func verifyRejectsMissingAndInaccurateContentLength() async throws {
        let payload = Data("IPA".utf8)
        let path = "/signed/app.ipa"
        let noLength = Self.verificationServer(payload: payload, override: (path, .init(200, body: payload, length: .omit)))
        try await noLength.run("verify", extra: ["--json"]).expectFailure("Content-Length")

        let wrongLength = Self.verificationServer(payload: payload, override: (path, .init(200, body: payload, length: .value(20))))
        try await wrongLength.run("verify", extra: ["--json"]).expectFailure("Content-Length")

        let work = try TestDirectory()
        let local = work.url.appendingPathComponent("larger.ipa")
        try Data("Longer IPA".utf8).write(to: local)
        let wrongFeed = Self.verificationServer(payload: payload, fingerprint: try IPAFingerprint.read(local))
        try await wrongFeed.run("verify", extra: ["--json"]).expectFailure("feed.json specifies")
    }

    private static func verificationServer(
        payload: Data, fingerprint: IPAFingerprint? = nil, bundleId: String = "com.example.app",
        checkHeaders: Bool = false, override: (String, MockHTTP.Response)? = nil
    ) -> MockHTTP {
        MockHTTP { request in
            let isFeed = request.url?.path == "/channel/feed.json"
            if checkHeaders {
                #expect(request.value(forHTTPHeaderField: "Authorization") == (isFeed ? "Bearer example" : nil))
            }
            if let (path, response) = override, request.url?.path == path { return response }
            switch request.url?.path {
            case "/channel/feed.json":
                var fields: [String: Any] = ["manifestURL": "https://\(request.url?.host ?? "example.com")/custom/manifest.plist?sig=example"]
                fields["sizeBytes"] = fingerprint?.sizeBytes
                fields["sha256"] = fingerprint?.sha256
                return .init(200, body: feed(build: 1, fields: fields))
            case "/custom/manifest.plist":
                return .init(200, body: try manifest(request: request, bundleId: bundleId))
            case "/signed/app.ipa":
                // The signature on an S3/R2 GetObject URL binds the request method.
                guard request.httpMethod == "GET" else { return .init(403, body: Data("SignatureDoesNotMatch".utf8)) }
                #expect(request.url?.query == "X-Amz-Signature=example&token=x%2Fy")
                return .init(200, body: payload)
            default:
                return .init(404)
            }
        }
    }

    private static func feed(build: Int, fields: [String: Any] = [:]) -> Data {
        let required: [String: Any] = ["schemaVersion": 1, "bundleId": "com.example.app", "version": "1.2", "build": build]
        return (try? JSONSerialization.data(withJSONObject: required.merging(fields) { _, value in value })) ?? Data()
    }

    private static func manifest(request: URLRequest, bundleId: String = "com.example.app", version: String = "1.2") throws -> Data {
        let url = "https://\(request.url?.host ?? "example.com")/signed/app.ipa?X-Amz-Signature=example&token=x%2Fy"
        let item = ["assets": [["kind": "software-package", "url": url]],
                    "metadata": ["bundle-identifier": bundleId, "bundle-version": version]] as [String: Any]
        return try PropertyListSerialization.data(fromPropertyList: ["items": [item]], format: .xml, options: 0)
    }
}

private final class MockHTTP: @unchecked Sendable {
    struct Response: Sendable {
        enum Length: Sendable { case actual, omit, value(Int) }
        let status: Int
        let body: Data
        let length: Length

        init(_ status: Int, body: Data = Data(), length: Length = .actual) {
            self.status = status
            self.body = body
            self.length = length
        }
    }

    private struct RecordedRequest {
        let method: String
        let path: String
    }

    private let host = "\(UUID().uuidString.lowercased()).example.com"
    private let handler: @Sendable (URLRequest) throws -> Response
    private let lock = NSLock()
    private var requests: [RecordedRequest] = []

    var paths: [String] { lock.withLock { requests.map(\.path) } }
    var methods: [String] { lock.withLock { requests.map(\.method) } }

    init(handler: @escaping @Sendable (URLRequest) throws -> Response) {
        self.handler = handler
    }

    func url(_ path: String) -> String { "https://\(host)/\(path)" }

    func run(_ command: String, channel: String? = nil, extra: [String] = []) async -> CommandResult {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockProtocol.self]
        MockProtocol.registry.set(self, for: host)
        defer { MockProtocol.registry.set(nil, for: host) }
        return await Command.execute([command, "--channel-url", channel ?? url("channel")] + extra, session: config)
    }

    private func respond(to request: URLRequest) throws -> Response {
        lock.withLock {
            requests.append(RecordedRequest(method: request.httpMethod ?? "", path: request.url?.path ?? ""))
        }
        return try handler(request)
    }

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var mocks: [String: MockHTTP] = [:]
        subscript(_ host: String) -> MockHTTP? { lock.withLock { mocks[host] } }
        func set(_ mock: MockHTTP?, for host: String) { lock.withLock { mocks[host] = mock } }
    }

    private final class MockProtocol: URLProtocol, @unchecked Sendable {
        static let registry = Registry()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            do {
                guard let url = request.url, let mock = Self.registry[url.host ?? ""] else {
                    throw URLError(.resourceUnavailable)
                }
                let response = try mock.respond(to: request)
                let headers: [String: String] = switch response.length {
                case .actual: ["Content-Length": String(response.body.count)]
                case .omit: [:]
                case .value(let count): ["Content-Length": String(count)]
                }
                guard let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: headers) else {
                    throw URLError(.badServerResponse)
                }
                client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
                for start in stride(from: 0, to: response.body.count, by: 8192) {
                    client?.urlProtocol(self, didLoad: response.body.subdata(in: start..<min(start + 8192, response.body.count)))
                }
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }
}

private struct RedirectServer: Sendable {
    let listener: NWListener
    let port: UInt16

    static func start() async throws -> Self {
        let queue = DispatchQueue(label: "iOSparkle tests redirect server")
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let response = request.hasPrefix("GET /channel/feed.json ")
                    ? "302 Found\r\nLocation: /login" : "404 Not Found"
                let bytes = Data("HTTP/1.1 \(response)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    if let port = listener.port {
                        continuation.resume(returning: Self(listener: listener, port: port.rawValue))
                    } else {
                        continuation.resume(throwing: URLError(.cannotConnectToHost))
                    }
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    listener.cancel()
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }
}

private extension URL {
    var percentEncodedPath: String? {
        URLComponents(url: self, resolvingAgainstBaseURL: true)?.percentEncodedPath
    }
}
