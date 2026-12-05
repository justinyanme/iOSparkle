import Foundation
import Testing
@testable import iOSparkle

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct UpdaterFeedTests {
    @Test func configuresAnEphemeralCachelessSession() {
        let defaults = Updater.Configuration()
        let session = Updater.Environment.makeFeedSession(requestTimeout: defaults.requestTimeout)
        defer { session.invalidateAndCancel() }
        let configuration = session.configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(configuration.timeoutIntervalForRequest == 4)
        #expect(configuration.httpCookieStorage !== HTTPCookieStorage.shared)
        #expect(configuration.urlCredentialStorage !== URLCredentialStorage.shared)
    }

    @Test func fetchesFeedWithStaticHeadersAndResolvesDefaultManifest() async throws {
        let harness = UpdaterHarness()
        harness.channelURL = URL(string: "https://ota.example.test/a%2Fb")!
        let updater = harness.makeUpdater(.init(requestTimeout: 1.5, feedHeaders: ["Authorization": "Bearer static"]))
        #expect(updater.state == .idle)
        #expect(updater.localVersion == "1.3.0")
        #expect(updater.localBuild == 117)
        #expect(updater.channelURL.absoluteString == "https://ota.example.test/a%2Fb/")

        let release = try #require(await updater.refreshNow())
        let request = try #require(harness.requests.first)
        #expect(request.url?.absoluteString == "https://ota.example.test/a%2Fb/feed.json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer static")
        #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(request.timeoutInterval == 1.5)
        #expect(release.bundleId == UpdaterHarness.bundleId)
        #expect(release.manifestURL.absoluteString == "https://ota.example.test/a%2Fb/manifest.plist")
        #expect(updater.state == .updateAvailable(release, .installable))
    }

    @Test func fetchesFreshAsyncHeadersForEachRequest() async {
        actor Authenticator {
            var requestNumber = 0

            func headers() -> [String: String] {
                requestNumber += 1
                return ["Authorization": "Bearer \(requestNumber)", "X-Channel": "dev"]
            }
        }

        let auth = Authenticator()
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater(.init(feedHeaders: { await auth.headers() }))
        #expect(await updater.refreshNow() != nil)
        #expect(await updater.refreshNow() != nil)
        #expect(harness.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer 1", "Bearer 2"])
        #expect(harness.requests.map { $0.value(forHTTPHeaderField: "X-Channel") } == ["dev", "dev"])
    }

    @Test func exposesAllReleaseMetadata() async throws {
        let harness = UpdaterHarness()
        harness.data = Data("""
            {
                "schemaVersion": 1, "bundleId": "\(UpdaterHarness.bundleId)", "version": "1.4.0", "build": 118,
                "manifestURL": "https://cdn.example.test/signed.plist?token=a%2Fb",
                "publishedAt": "2026-12-05T09:30:00.125Z", "commit": "79806e2e", "minimumOSVersion": "17.0",
                "releaseNotes": "Plain-text summary", "sizeBytes": 25629710,
                "sha256": "350930f5c6afe8738841fef0da90d968309033bcb5fb7e584bb96620e5df5a48"
            }
            """.utf8)
        let updater = harness.makeUpdater()
        let release = try #require(await updater.refreshNow())
        #expect(release.version == "1.4.0")
        #expect(release.build == 118)
        #expect(release.manifestURL.absoluteString == "https://cdn.example.test/signed.plist?token=a%2Fb")
        #expect(release.publishedAt == Date(timeIntervalSince1970: 1_796_463_000.125))
        #expect(release.commit == "79806e2e")
        #expect(release.minimumOSVersion == "17.0")
        #expect(release.releaseNotes == "Plain-text summary")
        #expect(release.sizeBytes == 25_629_710)
        #expect(release.sha256 == "350930f5c6afe8738841fef0da90d968309033bcb5fb7e584bb96620e5df5a48")
    }

    @Test(arguments: [116, 117])
    func retainsReleaseForReinstallWhenCurrent(build: Int) async throws {
        let harness = UpdaterHarness()
        harness.data = UpdaterHarness.feed(build: build)
        let updater = harness.makeUpdater()
        let release = try #require(await updater.refreshNow())
        #expect(updater.state == .upToDate(release, .installable))
    }

    @Test(arguments: [201, 304, 403, 500])
    func rejectsNon200Statuses(statusCode: Int) async {
        let harness = UpdaterHarness()
        harness.statusCode = statusCode
        let updater = harness.makeUpdater()
        #expect(await updater.refreshNow() == nil)
        #expect(updater.state == .unavailable)
    }

    @Test func rejectsNonHTTPResponsesAndNetworkErrors() async {
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater()
        harness.fetch = { request in
            (harness.data, URLResponse(url: request.url!, mimeType: nil, expectedContentLength: -1, textEncodingName: nil))
        }
        #expect(await updater.refreshNow() == nil)
        #expect(updater.state == .unavailable)

        for error in [URLError(.notConnectedToInternet), URLError(.timedOut), URLError(.cancelled)] {
            harness.fetch = { _ in throw error }
            #expect(await updater.refreshNow() == nil)
            #expect(updater.state == .unavailable)
        }
        harness.fetch = nil
    }

    @Test func ignoresMalformedFutureAndMismatchedFeeds() async {
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater()
        for data in [
            Data("{invalid".utf8),
            UpdaterHarness.feed(schemaVersion: 2),
            UpdaterHarness.feed(bundleId: "com.example.other.dev"),
            UpdaterHarness.feed(manifestURL: "http://ota.example.test/manifest.plist"),
        ] {
            harness.data = data
            #expect(await updater.refreshNow() == nil)
            #expect(updater.state == .unavailable)
        }

        harness.data = UpdaterHarness.feed()
        for missingID in [nil, ""] {
            harness.bundleInfo.id = missingID
            let missingBundleID = harness.makeUpdater()
            #expect(await missingBundleID.refreshNow() == nil)
            #expect(missingBundleID.state == .unavailable)
        }
    }

    @Test(arguments: ["http://ota.example.test/dev/", "https:///dev/"])
    func rejectsInsecureChannelsBeforeRequestingHeadersOrOpeningThePage(channel: String) async throws {
        actor HeaderProvider {
            var calls = 0

            func headers() -> [String: String] {
                calls += 1
                return ["Authorization": "Bearer example"]
            }
        }

        let harness = UpdaterHarness()
        harness.channelURL = try #require(URL(string: channel))
        harness.data = UpdaterHarness.feed(manifestURL: "https://ota.example.test/dev/manifest.plist")
        let provider = HeaderProvider()
        let updater = harness.makeUpdater(.init(feedHeaders: { await provider.headers() }))

        #expect(await updater.refreshNow() == nil)
        #expect(updater.state == .unavailable)
        #expect(await provider.calls == 0)
        #expect(harness.requests.isEmpty)
        #expect(await !updater.openChannelPage())
        #expect(harness.openedURLs.isEmpty)
    }

    @Test(arguments: ["http", "https"])
    func verifiesTheFinalFeedResponseURL(scheme: String) async throws {
        let harness = UpdaterHarness()
        let finalURL = try #require(URL(string: "\(scheme)://redirect.example.test/feed.json"))
        let response = try #require(HTTPURLResponse(url: finalURL, statusCode: 200, httpVersion: nil, headerFields: nil))
        let data = UpdaterHarness.feed(manifestURL: "https://ota.example.test/dev/manifest.plist")
        harness.fetch = { _ in (data, response) }
        let updater = harness.makeUpdater()

        let release = await updater.refreshNow()
        if scheme == "https" {
            let release = try #require(release)
            #expect(updater.state == .updateAvailable(release, .installable))
        } else {
            #expect(release == nil)
            #expect(updater.state == .unavailable)
        }
    }

    @Test(arguments: ["http", "https"])
    func redirectDelegateOnlyFollowsHTTPS(scheme: String) async throws {
        let session = Updater.Environment.makeFeedSession(requestTimeout: 4)
        defer { session.invalidateAndCancel() }
        let original = URLRequest(url: UpdaterHarness.channel)
        let task = session.dataTask(with: original)
        let response = UpdaterHarness.response(to: original, statusCode: 302)
        let url = try #require(URL(string: "\(scheme)://ota.example.test/redirected-feed.json"))
        var redirected = URLRequest(url: url)
        redirected.setValue("Bearer example", forHTTPHeaderField: "Authorization")

        let followed = await withCheckedContinuation { continuation in
            Updater.Environment.FeedRedirectDelegate().urlSession(
                session, task: task, willPerformHTTPRedirection: response, newRequest: redirected,
                completionHandler: { continuation.resume(returning: $0) }
            )
        }
        #expect(followed == (scheme == "https" ? redirected : nil))
    }
}
