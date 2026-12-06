import Foundation
import Testing
@testable import iOSparkle

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct UpdaterLifecycleTests {
    @Test func mountingInAnActiveWindowChecksImmediatelyAndThrottlesTheNextActivation() async {
        let harness = UpdaterHarness()
        harness.hasActiveWindowScene = true
        var presented: [Int] = []
        let updater = harness.makeUpdater(.init(customUpdatePresenter: { release, _ in
            presented.append(release.build)
        }))

        updater.startAutomaticChecks()
        #expect(updater.state == .checking)
        updater.startAutomaticChecks()
        await waitForCheck(updater)
        harness.observer?(.activated)
        #expect(updater.state != .checking)
        #expect(harness.requests.count == 1)
        #expect(harness.observationCount == 1)
        #expect(presented == [118])
    }

    @Test func releaseDeviceChecksOnActivationAndThrottlesForThirtySeconds() async throws {
        let harness = UpdaterHarness()
        var presentedBuilds: [Int] = []
        let updater = harness.makeUpdater(.init(customUpdatePresenter: { release, source in
            #expect(source.state == .updateAvailable(release, .installable))
            presentedBuilds.append(release.build)
        }))
        updater.startAutomaticChecks()
        updater.startAutomaticChecks()
        #expect(harness.observationCount == 1)
        #expect(harness.requests.isEmpty)

        harness.observer?(.activated)
        harness.observer?(.activated)
        #expect(updater.state == .checking)
        await waitForCheck(updater)
        #expect(harness.requests.count == 1)
        #expect(presentedBuilds == [118])

        harness.clock.advance(by: .seconds(29))
        harness.observer?(.activated)
        #expect(updater.state != .checking)
        #expect(try #require(await updater.refreshNow()).build == 118)
        #expect(harness.requests.count == 2)
        #expect(presentedBuilds == [118])

        harness.clock.advance(by: .seconds(1))
        harness.observer?(.activated)
        #expect(updater.state == .checking)
        await waitForCheck(updater)
        #expect(harness.requests.count == 3)
        #expect(presentedBuilds == [118, 118])
        updater.stopAutomaticChecks()
        updater.stopAutomaticChecks()
        #expect(harness.observer == nil)
        updater.startAutomaticChecks()
        #expect(harness.observationCount == 2)
    }

    @Test func automaticFailuresPreserveTheLastKnownState() async throws {
        let harness = UpdaterHarness()
        var presentations = 0
        let updater = harness.makeUpdater(.init(throttleInterval: .zero, customUpdatePresenter: { _, _ in
            presentations += 1
        }))
        updater.startAutomaticChecks()
        harness.statusCode = 500
        harness.observer?(.activated)
        #expect(updater.state == .checking)
        await waitForCheck(updater)
        #expect(updater.state == .idle)
        #expect(presentations == 0)

        harness.statusCode = 200
        let release = try #require(await updater.refreshNow())
        harness.data = UpdaterHarness.feed(schemaVersion: 2)
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(updater.state == .updateAvailable(release, .installable))
        #expect(presentations == 0)
        #expect(await updater.refreshNow() == nil)
        #expect(updater.state == .unavailable)
    }

    @Test(arguments: [false, true])
    func debugDeviceRequiresOverrideForAutomaticChecks(allowsAutomaticChecks: Bool) async {
        let harness = UpdaterHarness()
        harness.runtime.isDebugBuild = true
        var presentations = 0
        let updater = harness.makeUpdater(.init(
            allowsAutomaticChecksInDebugBuilds: allowsAutomaticChecks,
            customUpdatePresenter: { _, _ in presentations += 1 }
        ))
        updater.startAutomaticChecks()
        harness.observer?(.activated)
        #expect(updater.state == (allowsAutomaticChecks ? .checking : .idle))
        await waitForCheck(updater)
        #expect(harness.requests.count == (allowsAutomaticChecks ? 1 : 0))
        #expect(presentations == (allowsAutomaticChecks ? 1 : 0))

        #expect(await updater.refreshNow() != nil)
        #expect(await updater.installUpdate())
        #expect(harness.events == ["open", "restore", "exit:0"])
    }

    @Test(arguments: [116, 118])
    func simulatorExposesMetadataWithSimulatorTakingPrecedence(build: Int) async throws {
        let harness = UpdaterHarness()
        harness.runtime.isDebugBuild = true
        harness.runtime.isSimulator = true
        harness.data = UpdaterHarness.feed(build: build, minimumOSVersion: "99.0")
        let updater = harness.makeUpdater(.init(
            allowsAutomaticChecksInDebugBuilds: true,
            customUpdatePresenter: { _, _ in Issue.record("Unexpected simulator presentation") }
        ))
        updater.startAutomaticChecks()
        harness.observer?(.activated)
        #expect(updater.state == .idle)
        #expect(harness.requests.isEmpty)

        let release = try #require(await updater.refreshNow())
        #expect(updater.installability(for: release) == .simulatorUnsupported)
        let expected: Updater.State = build > 117
            ? .updateAvailable(release, .simulatorUnsupported)
            : .upToDate(release, .simulatorUnsupported)
        #expect(updater.state == expected)
        #expect(await !updater.installUpdate())
        #expect(harness.events.isEmpty)
    }

    @Test(arguments: [118, 117])
    func incompatibleDeviceKeepsMetadataAndSuppressesPresentationAndInstall(build: Int) async throws {
        let harness = UpdaterHarness()
        harness.runtime.operatingSystemVersion = .init(majorVersion: 16, minorVersion: 7, patchVersion: 2)
        harness.data = UpdaterHarness.feed(build: build, minimumOSVersion: "17.0")
        let updater = harness.makeUpdater(.init(customUpdatePresenter: { _, _ in
            Issue.record("Unexpected presentation for an incompatible OS")
        }))
        updater.startAutomaticChecks()
        harness.observer?(.activated)
        #expect(updater.state == .checking)
        await waitForCheck(updater)
        #expect(harness.requests.count == 1)
        let automaticState = updater.state
        let release = try #require(await updater.refreshNow())
        let installability = Updater.Installability.incompatibleOS(minimumVersion: "17.0")
        let expected: Updater.State = build > 117 ? .updateAvailable(release, installability) : .upToDate(release, installability)
        #expect(automaticState == expected)
        #expect(updater.state == expected)
        #expect(await !updater.installUpdate())
        #expect(harness.events.isEmpty)
    }

    @Test(arguments: [("17.0.0", true), ("17.0", true), ("17.0.1", false), ("16.10.2", true), ("17..0", false)])
    func comparesNumericOSComponents(minimumVersion: String, supported: Bool) async throws {
        let harness = UpdaterHarness()
        harness.data = UpdaterHarness.feed(minimumOSVersion: minimumVersion)
        let updater = harness.makeUpdater()
        let release = try #require(await updater.refreshNow())
        let expected: Updater.Installability = supported ? .installable : .incompatibleOS(minimumVersion: minimumVersion)
        #expect(updater.installability(for: release) == expected)
    }

    @Test func recognizesXCTestEnvironmentAndRuntimeClassMarkers() {
        let runtime = Updater.Environment.RuntimeEnvironment.self
        #expect(!runtime.detectsTests(environment: [:], classExists: { _ in false }))
        #expect(!runtime.detectsTests(environment: ["DYLD_INSERT_LIBRARIES": "libMainThreadChecker.dylib"], classExists: { _ in false }))
        for key in ["XCTestConfigurationFilePath", "XCTestSessionIdentifier", "XCTestBundlePath"] {
            #expect(runtime.detectsTests(environment: [key: ""], classExists: { _ in false }))
        }
        #expect(runtime.detectsTests(environment: ["DYLD_INSERT_LIBRARIES": "/tmp/XCTAutomationSupport"], classExists: { _ in false }))
        for className in ["XCTestCase", "XCTAutomationSession", "XCTTargetBootstrap"] {
            #expect(runtime.detectsTests(environment: [:], classExists: { $0 == className }))
        }
    }

    @Test func detectsAutomationLoadedAfterInitializationAndSilencesAutomaticWork() async {
        let harness = UpdaterHarness()
        harness.runtime.isRunningTests = { [weak harness] in
            Updater.Environment.RuntimeEnvironment.detectsTests(environment: [:]) {
                harness?.loadedRuntimeClasses.contains($0) == true
            }
        }
        harness.hasActiveWindowScene = true
        let updater = harness.makeUpdater(.init(
            allowsAutomaticChecksInDebugBuilds: true,
            customUpdatePresenter: { _, _ in Issue.record("Unexpected test host presentation") }
        ))

        harness.loadedRuntimeClasses.insert("XCTAutomationSession")
        updater.startAutomaticChecks()
        harness.observer?(.activated)
        #expect(updater.state == .idle)
        #expect(harness.requests.isEmpty)
        #expect(await updater.refreshNow() != nil)
    }

    @Test func suppressesPresentationWhenTestAutomationLoadsDuringTheFeedRequest() async {
        let harness = UpdaterHarness()
        harness.runtime.isRunningTests = { [weak harness] in
            Updater.Environment.RuntimeEnvironment.detectsTests(environment: [:]) {
                harness?.loadedRuntimeClasses.contains($0) == true
            }
        }
        let started = Gate()
        let finish = Gate()
        harness.fetch = { request in
            started.open()
            await finish.wait()
            return (UpdaterHarness.feed(), UpdaterHarness.response(to: request))
        }
        let updater = harness.makeUpdater(.init(customUpdatePresenter: { _, _ in
            Issue.record("Unexpected presentation after test automation loaded")
        }))
        updater.startAutomaticChecks()
        harness.observer?(.activated)
        await started.wait()
        harness.loadedRuntimeClasses.insert("XCTTargetBootstrap")
        finish.open()
        await waitForCheck(updater)
        #expect(harness.requests.count == 1)
    }

    @Test func automaticPresentationSupportsHeadlessBuiltInAndCustomModes() async {
        let harness = UpdaterHarness()
        var presentations: [String] = []
        let headless = harness.makeUpdater(.init(presentsAutomaticAlert: false))
        headless.automaticUpdatePresenter = { _, _ in presentations.append("built-in") }
        headless.startAutomaticChecks()
        harness.observer?(.activated)
        await waitForCheck(headless)
        #expect(presentations.isEmpty)
        if case let .updateAvailable(release, .installable) = headless.state {
            #expect(release.build == 118)
        } else {
            Issue.record("Expected an available update")
        }
        headless.stopAutomaticChecks()

        let builtIn = harness.makeUpdater(.init(throttleInterval: .zero))
        builtIn.automaticUpdatePresenter = { _, _ in presentations.append("built-in") }
        builtIn.startAutomaticChecks()
        harness.data = UpdaterHarness.feed(build: 117)
        harness.observer?(.activated)
        await waitForCheck(builtIn)
        #expect(presentations.isEmpty)
        harness.data = UpdaterHarness.feed()
        harness.observer?(.activated)
        await waitForCheck(builtIn)
        #expect(presentations == ["built-in"])
        builtIn.stopAutomaticChecks()

        for presentsAutomaticAlert in [false, true] {
            let custom = harness.makeUpdater(.init(
                presentsAutomaticAlert: presentsAutomaticAlert,
                customUpdatePresenter: { _, _ in presentations.append("custom") }
            ))
            custom.automaticUpdatePresenter = { _, _ in Issue.record("Custom presenters take priority") }
            custom.startAutomaticChecks()
            harness.observer?(.activated)
            await waitForCheck(custom)
            custom.stopAutomaticChecks()
        }
        #expect(presentations == ["built-in", "custom", "custom"])
    }

    @Test func dismissalsPersistPerChannelAndBundleAndSkipOnlyTheDismissedBuild() async {
        let suite = "iOSparkleTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let harness = UpdaterHarness()
        harness.dismissalStore = .userDefaults(defaults)
        var original: Updater? = harness.makeUpdater()
        original?.dismissUpdate(build: 118)
        original = nil

        harness.isBusy = true
        var presented: [Int] = []
        harness.dismissalStore = .userDefaults(UserDefaults(suiteName: suite)!)
        let updater = harness.makeUpdater(.init(
            throttleInterval: .zero,
            isBusy: { harness.isBusy },
            customUpdatePresenter: { release, _ in presented.append(release.build) }
        ))
        #expect(updater.dismissedBuild == 118)
        harness.channelURL = URL(string: "https://ota.example.test/another-channel")!
        #expect(harness.makeUpdater().dismissedBuild == nil)
        harness.channelURL = UpdaterHarness.channel.appendingPathComponent("", isDirectory: true)
        #expect(harness.makeUpdater().dismissedBuild == 118)
        harness.bundleInfo.id = "com.example.other.dev"
        #expect(harness.makeUpdater().dismissedBuild == nil)
        harness.bundleInfo.id = UpdaterHarness.bundleId

        updater.startAutomaticChecks()
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(presented.isEmpty)
        harness.data = UpdaterHarness.feed(build: 119)
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(presented.isEmpty)
        harness.isBusy = false
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(presented == [119])

        harness.data = UpdaterHarness.feed()
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(presented == [119])
        updater.resetDismissedUpdate()
        #expect(updater.dismissedBuild == nil)
        #expect(harness.makeUpdater().dismissedBuild == nil)
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(presented == [119, 118])
    }

    @Test func sceneLifecycleObserveNotificationsFiltersScenesAndCancelsObservers() {
        final class FakeScene: Sendable {
            let isWindow: Bool
            init(isWindow: Bool) { self.isWindow = isWindow }
        }
        @MainActor
        final class State {
            var otherActive = true
            var received: [Updater.Environment.SceneLifecycle.Event] = []
        }

        let center = NotificationCenter()
        let activated = Notification.Name("UpdaterLifecycleTests.activated")
        let deactivated = Notification.Name("UpdaterLifecycleTests.deactivated")
        let backgrounded = Notification.Name("UpdaterLifecycleTests.backgrounded")
        let names: [(Notification.Name, Updater.Environment.SceneLifecycle.Event)] = [
            (activated, .activated),
            (deactivated, .deactivated),
            (backgrounded, .enteredBackground),
        ]

        let windowScene = FakeScene(isWindow: true)
        let auxScene = FakeScene(isWindow: false)
        let state = State()

        var subscription = Updater.Environment.SceneLifecycle.observeNotifications(
            center: center,
            names: names,
            windowScenesOnly: true,
            isWindowScene: { (scene: FakeScene) in scene.isWindow },
            otherActiveSceneExists: { _ in state.otherActive },
            receive: { state.received.append($0) }
        )

        center.post(name: activated, object: nil)
        center.post(name: activated, object: NSObject())
        center.post(name: activated, object: auxScene)
        #expect(state.received.isEmpty)

        center.post(name: activated, object: windowScene)
        center.post(name: deactivated, object: windowScene)
        center.post(name: backgrounded, object: windowScene)
        #expect(state.received == [.activated])

        state.otherActive = false
        center.post(name: deactivated, object: windowScene)
        center.post(name: backgrounded, object: windowScene)
        #expect(state.received == [.activated, .deactivated, .enteredBackground])

        subscription.cancel()
        center.post(name: activated, object: windowScene)
        #expect(state.received == [.activated, .deactivated, .enteredBackground])

        state.received.removeAll()
        subscription = Updater.Environment.SceneLifecycle.observeNotifications(
            center: center,
            names: names,
            windowScenesOnly: false,
            isWindowScene: { (scene: FakeScene) in scene.isWindow },
            otherActiveSceneExists: { _ in false },
            receive: { state.received.append($0) }
        )
        center.post(name: activated, object: auxScene)
        #expect(state.received == [.activated])
        subscription.cancel()
    }
}
