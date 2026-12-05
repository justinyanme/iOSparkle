import Combine
import Foundation

@MainActor
public final class IOSparkleUpdater: ObservableObject {
    public struct Release: Sendable, Equatable {
        public let bundleId: String
        public let version: String
        public let build: Int
        public let manifestURL: URL
        public let publishedAt: Date?
        public let commit: String?
        public let minimumOSVersion: String?
        public let releaseNotes: String?
        public let sizeBytes: Int64?
        public let sha256: String?

        /// Creates release metadata, including sample releases for Settings previews.
        public init(
            bundleId: String, version: String, build: Int, manifestURL: URL, publishedAt: Date? = nil,
            commit: String? = nil, minimumOSVersion: String? = nil, releaseNotes: String? = nil,
            sizeBytes: Int64? = nil, sha256: String? = nil
        ) {
            self.bundleId = bundleId
            self.version = version
            self.build = build
            self.manifestURL = manifestURL
            self.publishedAt = publishedAt
            self.commit = commit
            self.minimumOSVersion = minimumOSVersion
            self.releaseNotes = releaseNotes
            self.sizeBytes = sizeBytes
            self.sha256 = sha256
        }
    }

    public enum Installability: Sendable, Equatable {
        case installable
        case simulatorUnsupported
        case incompatibleOS(minimumVersion: String)
    }

    public enum State: Sendable, Equatable {
        case idle
        case checking
        case updateAvailable(Release, Installability)
        case upToDate(Release?, Installability)
        case unavailable
    }

    public struct Configuration: Sendable {
        public var throttleInterval: Duration
        public var requestTimeout: TimeInterval
        public var feedHeaders: (@Sendable () async -> [String: String])?
        public var presentsAutomaticAlert: Bool
        public var allowsAutomaticChecksInDebugBuilds: Bool
        public var isBusy: (@MainActor () -> Bool)?
        public var customUpdatePresenter: (@MainActor (Release, IOSparkleUpdater) -> Void)?
        public var beforeExitForInstall: (@MainActor () async -> Void)?
        public var exitHookTimeout: Duration

        public init(
            throttleInterval: Duration = .seconds(30),
            requestTimeout: TimeInterval = 4,
            feedHeaders: (@Sendable () async -> [String: String])? = nil,
            presentsAutomaticAlert: Bool = true,
            allowsAutomaticChecksInDebugBuilds: Bool = false,
            isBusy: (@MainActor () -> Bool)? = nil,
            customUpdatePresenter: (@MainActor (Release, IOSparkleUpdater) -> Void)? = nil,
            beforeExitForInstall: (@MainActor () async -> Void)? = nil,
            exitHookTimeout: Duration = .seconds(2)
        ) {
            self.throttleInterval = throttleInterval
            self.requestTimeout = requestTimeout
            self.feedHeaders = feedHeaders
            self.presentsAutomaticAlert = presentsAutomaticAlert
            self.allowsAutomaticChecksInDebugBuilds = allowsAutomaticChecksInDebugBuilds
            self.isBusy = isBusy
            self.customUpdatePresenter = customUpdatePresenter
            self.beforeExitForInstall = beforeExitForInstall
            self.exitHookTimeout = exitHookTimeout
        }

        public init(
            throttleInterval: Duration = .seconds(30),
            requestTimeout: TimeInterval = 4,
            feedHeaders: [String: String],
            presentsAutomaticAlert: Bool = true,
            allowsAutomaticChecksInDebugBuilds: Bool = false,
            isBusy: (@MainActor () -> Bool)? = nil,
            customUpdatePresenter: (@MainActor (Release, IOSparkleUpdater) -> Void)? = nil,
            beforeExitForInstall: (@MainActor () async -> Void)? = nil,
            exitHookTimeout: Duration = .seconds(2)
        ) {
            self.init(
                throttleInterval: throttleInterval,
                requestTimeout: requestTimeout,
                feedHeaders: { feedHeaders },
                presentsAutomaticAlert: presentsAutomaticAlert,
                allowsAutomaticChecksInDebugBuilds: allowsAutomaticChecksInDebugBuilds,
                isBusy: isBusy,
                customUpdatePresenter: customUpdatePresenter,
                beforeExitForInstall: beforeExitForInstall,
                exitHookTimeout: exitHookTimeout
            )
        }
    }

    @Published public private(set) var state: State = .idle
    public let channelURL: URL
    public var localVersion: String? { environment.bundleInfo.version }
    public var localBuild: Int? { environment.bundleInfo.build }
    public var dismissedBuild: Int? { environment.dismissedStore.read(dismissalKey) }

    var localBundleId: String? { environment.bundleInfo.id }
    let isPreview: Bool
    var automaticUpdatePresenter: (@MainActor (Release, IOSparkleUpdater) -> Void)?

    private let configuration: Configuration
    private let environment: Environment
    private let dismissalKey: String
    private var sceneObservation: AnyCancellable?
    private var lastAutomaticCheck: ContinuousClock.Instant?
    private var activeCheck: Check?
    private var isInstalling = false

    private struct Check: Sendable {
        let id: UUID
        let previousState: State
        let isAutomatic: Bool
        let task: Task<Void, Never>
        let completion: AsyncStream<Release>.Continuation

        func cancel() {
            task.cancel()
            completion.finish()
        }
    }

    public convenience init(channelURL: URL, configuration: Configuration = .init()) {
        self.init(
            channelURL: channelURL,
            configuration: configuration,
            environment: .live(requestTimeout: configuration.requestTimeout, windowScenesOnly: configuration.presentsAutomaticAlert)
        )
        #if canImport(UIKit)
        if configuration.presentsAutomaticAlert, configuration.customUpdatePresenter == nil {
            automaticUpdatePresenter = AutomaticUpdateAlert.present
        }
        #endif
    }

    init(channelURL: URL, configuration: Configuration, environment: Environment, previewState: State? = nil) {
        let directory = channelURL.absoluteURL.appendingPathComponent("", isDirectory: true)
        self.channelURL = directory
        self.configuration = configuration
        self.environment = environment
        isPreview = previewState != nil
        dismissalKey = "iOSparkle.dismissedBuild.\(environment.bundleInfo.id ?? "").\(directory.absoluteString)"
        if let previewState { state = previewState }
    }

    /// Creates an isolated updater whose state stays seeded when checked.
    public static func preview(
        state: State,
        channelURL: URL = URL(string: "https://ota.example.com/app-dev/")!,
        localVersion: String = "1.0.0",
        localBuild: Int = 100,
        dismissedBuild: Int? = nil
    ) -> IOSparkleUpdater {
        IOSparkleUpdater(
            channelURL: channelURL,
            configuration: .init(presentsAutomaticAlert: false),
            environment: .preview(
                bundleId: state.release?.bundleId ?? "com.example.app.dev",
                version: localVersion, build: localBuild, dismissedBuild: dismissedBuild
            ),
            previewState: state
        )
    }

    deinit {
        activeCheck?.cancel()
    }

    public func startAutomaticChecks() {
        guard !isPreview, sceneObservation == nil else { return }
        sceneObservation = environment.sceneLifecycle.observe { [weak self] event in
            switch event {
            case .activated:
                self?.checkOnActivation()
            case .deactivated, .enteredBackground:
                self?.cancelCheck()
            }
        }
        if environment.sceneLifecycle.hasActiveWindowScene() {
            checkOnActivation()
        }
    }

    public func stopAutomaticChecks() {
        sceneObservation?.cancel()
        sceneObservation = nil
        if activeCheck?.isAutomatic == true {
            cancelCheck()
        }
    }

    @discardableResult
    func refreshOnSettingsEntry() async -> Release? {
        guard !isPreview else { return nil }
        return await refreshNow()
    }

    /// Refreshes the Feed immediately without invoking automatic presentation.
    @discardableResult
    public func refreshNow() async -> Release? {
        guard !Task.isCancelled else { return nil }
        if isPreview { return state.release }
        guard let (id, result) = beginCheck(isAutomatic: false) else { return nil }
        var iterator = result.makeAsyncIterator()
        let release = await iterator.next()
        if Task.isCancelled {
            if activeCheck?.id == id {
                cancelCheck()
            }
            return nil
        }
        return release
    }

    public func installability(for release: Release) -> Installability {
        if isPreview, state.release == release {
            switch state {
            case let .updateAvailable(_, installability), let .upToDate(_, installability): return installability
            default: break
            }
        }
        if environment.runtimeEnvironment.isSimulator {
            return .simulatorUnsupported
        }
        if let minimumVersion = release.minimumOSVersion, !supportsOS(minimumVersion) {
            return .incompatibleOS(minimumVersion: minimumVersion)
        }
        return .installable
    }

    public func dismissUpdate(build: Int) {
        objectWillChange.send()
        environment.dismissedStore.write(build, dismissalKey)
    }

    public func resetDismissedUpdate() {
        objectWillChange.send()
        environment.dismissedStore.write(nil, dismissalKey)
    }

    @discardableResult
    public func installUpdate() async -> Bool {
        guard !isInstalling else { return false }
        let release: Release
        switch activeCheck?.previousState ?? state {
        case let .updateAvailable(current, .installable), let .upToDate(.some(current), .installable):
            release = current
        default:
            return false
        }

        guard Self.isHTTPS(release.manifestURL),
              let installURL = URL(string: ITMSURLBuilder.installURL(for: release.manifestURL.absoluteString))
        else { return false }

        isInstalling = true
        defer { isInstalling = false }
        cancelCheck()
        guard await environment.urlOpener(installURL) else { return false }

        environment.sceneLifecycle.saveRestorationActivities()
        if let hook = configuration.beforeExitForInstall {
            await Self.runExitHook(hook, timeout: configuration.exitHookTimeout, clock: environment.clock)
        }
        environment.exitProcess(0)
        return true
    }

    @discardableResult
    public func openChannelPage() async -> Bool {
        guard Self.isHTTPS(channelURL) else { return false }
        return await environment.urlOpener(channelURL)
    }

    private func checkOnActivation() {
        let runtime = environment.runtimeEnvironment
        guard !isInstalling, !runtime.isSimulator,
              !runtime.isDebugBuild || configuration.allowsAutomaticChecksInDebugBuilds,
              activeCheck == nil, !runtime.isRunningTests()
        else { return }

        let now = environment.clock.now()
        if let lastAutomaticCheck, lastAutomaticCheck.duration(to: now) < configuration.throttleInterval {
            return
        }
        lastAutomaticCheck = now
        _ = beginCheck(isAutomatic: true)
    }

    private func beginCheck(isAutomatic: Bool) -> (UUID, AsyncStream<Release>)? {
        guard Self.isHTTPS(channelURL) else {
            state = .unavailable
            return nil
        }
        let previousState = activeCheck?.previousState ?? state
        activeCheck?.cancel()

        let id = UUID()
        let (result, completion) = AsyncStream<Release>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self, channelURL, configuration, bundleInfo = environment.bundleInfo,
                           fetcher = environment.fetcher] in
            defer { completion.finish() }
            let release = await Self.fetchRelease(
                channelURL: channelURL, configuration: configuration, localBundleId: bundleInfo.id, fetcher: fetcher
            )
            guard let self, let check = activeCheck, check.id == id else { return }
            activeCheck = nil
            guard !Task.isCancelled else {
                state = check.previousState
                return
            }
            guard let release else {
                state = isAutomatic ? check.previousState : .unavailable
                return
            }

            let installability = installability(for: release)
            let isNewer = release.build > (localBuild ?? 0)
            state = isNewer ? .updateAvailable(release, installability) : .upToDate(release, installability)
            if isAutomatic, isNewer, installability == .installable {
                presentAutomaticUpdate(release)
            }
            completion.yield(release)
        }
        activeCheck = Check(id: id, previousState: previousState, isAutomatic: isAutomatic, task: task, completion: completion)
        state = .checking
        return (id, result)
    }

    private func cancelCheck() {
        guard let check = activeCheck else { return }
        activeCheck = nil
        check.cancel()
        state = check.previousState
    }

    private func presentAutomaticUpdate(_ release: Release) {
        guard !isInstalling, !environment.runtimeEnvironment.isRunningTests(),
              dismissedBuild != release.build, configuration.isBusy?() != true
        else { return }
        if let customPresenter = configuration.customUpdatePresenter {
            customPresenter(release, self)
        } else if configuration.presentsAutomaticAlert {
            automaticUpdatePresenter?(release, self)
        }
    }

    private static func fetchRelease(
        channelURL: URL, configuration: Configuration, localBundleId: String?, fetcher: Environment.Fetcher
    ) async -> Release? {
        do {
            try Task.checkCancellation()
            var request = URLRequest(
                url: channelURL.appendingPathComponent("feed.json"),
                cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                timeoutInterval: configuration.requestTimeout
            )
            if let feedHeaders = configuration.feedHeaders {
                for (field, value) in await feedHeaders() {
                    request.setValue(value, forHTTPHeaderField: field)
                }
            }
            try Task.checkCancellation()
            let (data, response) = try await fetcher(request)
            try Task.checkCancellation()
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { return nil }
            if let finalURL = response.url, !isHTTPS(finalURL) { return nil }
            let feed = try Feed.decode(from: data)
            guard let localBundleId, !localBundleId.isEmpty, feed.bundleId == localBundleId,
                  let manifestURL = feed.resolvedManifestURL(relativeTo: channelURL), isHTTPS(manifestURL)
            else { return nil }

            return Release(
                bundleId: feed.bundleId, version: feed.version, build: feed.build, manifestURL: manifestURL,
                publishedAt: feed.publishedAt, commit: feed.commit, minimumOSVersion: feed.minimumOSVersion,
                releaseNotes: feed.releaseNotes, sizeBytes: feed.sizeBytes, sha256: feed.sha256
            )
        } catch {
            return nil
        }
    }

    nonisolated static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
    }

    private func supportsOS(_ minimumVersion: String) -> Bool {
        let components = minimumVersion.split(separator: ".", omittingEmptySubsequences: false)
        let required = components.compactMap { component -> Int? in
            guard component.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(component)
        }
        guard !required.isEmpty, required.count == components.count else { return false }

        let version = environment.runtimeEnvironment.operatingSystemVersion
        let current = [version.majorVersion, version.minorVersion, version.patchVersion]
        for index in 0..<max(current.count, required.count) {
            let actual = index < current.count ? current[index] : 0
            let minimum = index < required.count ? required[index] : 0
            if actual != minimum { return actual > minimum }
        }
        return true
    }

    private static func runExitHook(_ hook: @escaping @MainActor () async -> Void, timeout: Duration, clock: Environment.Clock) async {
        let deadline = clock.now().advanced(by: timeout)
        // A structured task group would still wait for a hook that ignores cancellation.
        // The handoff also needs to finish if the caller is cancelled after opening the URL.
        await Task {
            let (done, signal) = AsyncStream<Void>.makeStream()
            let timeoutTask = Task {
                try? await clock.sleepUntil(deadline)
                signal.finish()
            }
            let hookTask = Task {
                await hook()
                signal.finish()
            }
            var iterator = done.makeAsyncIterator()
            _ = await iterator.next()
            timeoutTask.cancel()
            hookTask.cancel()
        }.value
    }
}

extension IOSparkleUpdater.State {
    var release: IOSparkleUpdater.Release? {
        switch self {
        case let .updateAvailable(release, _): release
        case let .upToDate(release, _): release
        case .idle, .checking, .unavailable: nil
        }
    }
}
