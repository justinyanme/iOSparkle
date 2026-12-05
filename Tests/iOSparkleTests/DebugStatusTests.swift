import Foundation
import Testing
@testable import iOSparkle

@MainActor
struct DebugStatusTests {
    @Test(arguments: [117, 118])
    func settingsEntryRefreshesALoadedFeedDuringTheAutomaticThrottle(build: Int) async {
        let harness = UpdaterHarness()
        harness.data = UpdaterHarness.feed(build: build)
        let updater = harness.makeUpdater()
        updater.startAutomaticChecks()
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(updater.state.release?.build == build)
        #expect(harness.requests.count == 1)

        harness.data = UpdaterHarness.feed(build: 119)
        harness.observer?(.activated)
        #expect(updater.state.release?.build == build)
        #expect(await updater.refreshOnSettingsEntry()?.build == 119)
        #expect(harness.requests.count == 2)
    }

    @Test func settingsEntryRetriesAfterAnUnavailableFeed() async {
        let harness = UpdaterHarness()
        harness.statusCode = 503
        let updater = harness.makeUpdater()
        #expect(await updater.refreshOnSettingsEntry() == nil)
        #expect(updater.state == .unavailable)

        harness.statusCode = 200
        #expect(await updater.refreshOnSettingsEntry()?.build == 118)
        #expect(harness.requests.count == 2)
    }

    @Test func settingsEntrySkipsRefreshForPreview() async {
        let release = sampleRelease()
        let state = Updater.State.updateAvailable(release, .installable)
        let updater = Updater.preview(state: state)

        #expect(await updater.refreshOnSettingsEntry() == nil)
        #expect(await updater.refreshNow() == release)
        #expect(updater.state == state)
    }

    @Test func previewSeedsEveryPanelStateAndLeavesItInPlace() async {
        let current = sampleRelease(build: 100)
        let newer = sampleRelease()
        let cases: [(Updater.State, DebugStatus, DebugStatus.Action)] = [
            (.checking, .checking, .progress),
            (.updateAvailable(newer, .installable), .updateAvailable, .install(.update)),
            (.upToDate(current, .installable), .upToDate, .install(.reinstall)),
            (.updateAvailable(newer, .incompatibleOS(minimumVersion: "18.4")), .incompatibleOS(minimumVersion: "18.4"), .disabled),
            (.upToDate(current, .incompatibleOS(minimumVersion: "19.0")), .incompatibleOS(minimumVersion: "19.0"), .disabled),
            (.updateAvailable(newer, .simulatorUnsupported), .simulator, .disabled),
            (.upToDate(current, .simulatorUnsupported), .simulator, .disabled),
            (.unavailable, .unavailable(notYetLoaded: false), .check),
            (.idle, .unavailable(notYetLoaded: true), .check),
            (.upToDate(nil, .installable), .unavailable(notYetLoaded: false), .check),
        ]

        for (state, expectedStatus, expectedAction) in cases {
            let updater = Updater.preview(state: state)
            #expect(updater.state == state)
            #expect(updater.localVersion == "1.0.0")
            #expect(updater.localBuild == 100)
            #expect(updater.channelURL.absoluteString == "https://ota.example.com/app-dev/")
            #expect(updater.dismissedBuild == nil)
            let status = DebugStatus(updater.state)
            #expect(status == expectedStatus)
            #expect(status.action == expectedAction)
            for language in Strings.Language.allCases {
                let strings = Strings(language: language)
                #expect(!strings[status.title].isEmpty)
                #expect(!status.detail(in: strings).isEmpty)
            }

            updater.startAutomaticChecks()
            #expect(await updater.refreshNow() == state.release)
            #expect(await !updater.openChannelPage())
            #expect(await !updater.installUpdate())
            updater.stopAutomaticChecks()
            #expect(updater.state == state)
        }
    }

    @Test func previewOverridesInstalledMetadataAndIsolatesDismissals() {
        let release = sampleRelease()
        let state = Updater.State.updateAvailable(release, .simulatorUnsupported)
        let channel = URL(string: "https://ota.example.test/preview/")!
        let updater = Updater.preview(state: state, channelURL: channel, localVersion: "1.2.3", localBuild: 112, dismissedBuild: 118)
        let other = Updater.preview(state: state, channelURL: channel, dismissedBuild: 117)

        #expect(updater.channelURL == channel)
        #expect(updater.localVersion == "1.2.3")
        #expect(updater.localBuild == 112)
        #expect(updater.localBundleId == release.bundleId)
        #expect(updater.installability(for: release) == .simulatorUnsupported)
        #expect(updater.dismissedBuild == 118)
        updater.resetDismissedUpdate()
        #expect(updater.dismissedBuild == nil)
        #expect(updater.state == state)
        updater.dismissUpdate(build: 119)
        #expect(updater.dismissedBuild == 119)
        #expect(other.dismissedBuild == 117)
    }
}
