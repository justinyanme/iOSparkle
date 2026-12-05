import Combine
import Foundation
@testable import iOSparkle

typealias Updater = IOSparkleUpdater

@MainActor
final class UpdaterHarness {
    static let channel = URL(string: "https://ota.example.test/my-app-dev")!
    static let bundleId = "com.example.myapp.dev"

    var channelURL = channel
    var bundleInfo = Updater.Environment.BundleInfo(id: bundleId, version: "1.3.0", build: 117)
    var runtime = Updater.Environment.RuntimeEnvironment(
        isDebugBuild: false, isSimulator: false, isRunningTests: { false },
        operatingSystemVersion: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0)
    )
    let clock = TestClock()
    var fetch: Updater.Environment.Fetcher?
    var data = feed()
    var statusCode = 200
    var requests: [URLRequest] = []
    var isBusy = false
    var opener: @MainActor (URL) async -> Bool = { _ in true }
    var openedURLs: [URL] = []
    var dismissedBuilds: [String: Int] = [:]
    var dismissalStore: Updater.Environment.DismissedStore?
    var events: [String] = []
    var hasActiveWindowScene = false
    var loadedRuntimeClasses: Set<String> = []
    var observationCount = 0
    var observer: (@MainActor (Updater.Environment.SceneLifecycle.Event) -> Void)?

    func makeUpdater(_ configuration: Updater.Configuration = .init()) -> Updater {
        Updater(channelURL: channelURL, configuration: configuration, environment: .init(
            clock: clock.environment,
            fetcher: { request in
                self.requests.append(request)
                if let fetch = self.fetch { return try await fetch(request) }
                return (self.data, Self.response(to: request, statusCode: self.statusCode))
            },
            urlOpener: { url in
                self.openedURLs.append(url)
                self.events.append("open")
                return await self.opener(url)
            },
            sceneLifecycle: .init(
                observe: { receive in
                    self.observationCount += 1
                    self.observer = receive
                    return AnyCancellable { self.observer = nil }
                },
                hasActiveWindowScene: { self.hasActiveWindowScene },
                saveRestorationActivities: { self.events.append("restore") }
            ),
            bundleInfo: bundleInfo,
            runtimeEnvironment: runtime,
            dismissedStore: dismissalStore ?? .init(
                read: { self.dismissedBuilds[$0] },
                write: { self.dismissedBuilds[$1] = $0 }
            ),
            exitProcess: { self.events.append("exit:\($0)") }
        ))
    }

    static func feed(
        build: Int = 118, schemaVersion: Int = 1, bundleId: String = bundleId, minimumOSVersion: String? = nil,
        manifestURL: String? = nil
    ) -> Data {
        var fields: [String: Any] = [
            "schemaVersion": schemaVersion,
            "bundleId": bundleId,
            "version": "1.4.0",
            "build": build,
        ]
        fields["minimumOSVersion"] = minimumOSVersion
        fields["manifestURL"] = manifestURL
        return try! JSONSerialization.data(withJSONObject: fields)
    }

    static func response(to request: URLRequest, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
    }
}

/// A test gate that stays closed even if the waiting task is cancelled.
@MainActor
final class Gate {
    private var isOpen = false
    private var waiter: CheckedContinuation<Void, Never>?

    func wait() async {
        if !isOpen {
            await withCheckedContinuation { waiter = $0 }
        }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}

@MainActor
final class TestClock {
    private(set) var now = ContinuousClock().now
    private(set) var deadlines: [ContinuousClock.Instant] = []
    let didSleep = Gate()
    let didCancelSleep = Gate()
    private var sleepers: [UUID: (ContinuousClock.Instant, AsyncStream<Void>.Continuation)] = [:]

    var environment: Updater.Environment.Clock {
        .init(now: { self.now }, sleepUntil: { try await self.sleep(until: $0) })
    }

    func advance(by duration: Duration) {
        now = now.advanced(by: duration)
        for (deadline, sleeper) in sleepers.values where deadline <= now {
            sleeper.finish()
        }
    }

    private func sleep(until deadline: ContinuousClock.Instant) async throws {
        deadlines.append(deadline)
        didSleep.open()
        guard now < deadline else { return }

        let id = UUID()
        let (sleep, wake) = AsyncStream<Void>.makeStream()
        sleepers[id] = (deadline, wake)
        defer { sleepers[id] = nil }
        var iterator = sleep.makeAsyncIterator()
        _ = await iterator.next()
        if Task.isCancelled {
            didCancelSleep.open()
            throw CancellationError()
        }
    }
}

@MainActor
func waitForCheck(_ updater: Updater) async {
    let (states, signal) = AsyncStream<Updater.State>.makeStream()
    let observer = updater.$state.sink { signal.yield($0) }
    defer { observer.cancel() }
    for await state in states where state != .checking {
        return
    }
}
