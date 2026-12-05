import Foundation
import Testing
@testable import iOSparkle

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct UpdaterInstallTests {
    @Test func refusedSystemOpenHasNoRestorationHookOrExitAndCanBeRetried() async throws {
        let harness = UpdaterHarness()
        harness.opener = { _ in false }
        let updater = harness.makeUpdater(.init(beforeExitForInstall: { harness.events.append("hook") }))
        let release = try #require(await updater.refreshNow())

        #expect(await !updater.installUpdate())
        #expect(harness.events == ["open"])
        #expect(harness.clock.deadlines.isEmpty)
        #expect(updater.state == .updateAvailable(release, .installable))

        harness.opener = { _ in true }
        #expect(await updater.installUpdate())
        #expect(harness.events == ["open", "open", "restore", "hook", "exit:0"])
    }

    @Test func reinstallsCurrentReleaseWithExactSignedManifestEncoding() async throws {
        struct Vector: Decodable {
            let manifestURL: String
            let itmsURL: String
        }

        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/feed-v1/rfc3986-vectors.json")
        let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: fixture))
        let signed = try #require(vectors.first { $0.manifestURL.contains("my%20app") })

        let harness = UpdaterHarness()
        harness.data = UpdaterHarness.feed(build: 117, manifestURL: signed.manifestURL)
        let updater = harness.makeUpdater(.init(feedHeaders: ["Authorization": "Bearer feed-only"]))
        let release = try #require(await updater.refreshNow())
        #expect(updater.state == .upToDate(release, .installable))
        #expect(await updater.installUpdate())
        #expect(harness.openedURLs.map(\.absoluteString) == [signed.itmsURL])
        #expect(harness.requests.count == 1)
        #expect(harness.events == ["open", "restore", "exit:0"])
    }

    @Test func exitsAfterTwoSecondsEvenWhenTheHookIgnoresCancellation() async {
        let harness = UpdaterHarness()
        let hookStarted = Gate()
        let releaseHook = Gate()
        let hookFinished = Gate()
        let updater = harness.makeUpdater(.init(beforeExitForInstall: {
            harness.events.append("hook")
            hookStarted.open()
            await releaseHook.wait()
            #expect(Task.isCancelled)
            hookFinished.open()
        }))
        #expect(await updater.refreshNow() != nil)

        let install = Task { await updater.installUpdate() }
        await hookStarted.wait()
        await harness.clock.didSleep.wait()
        #expect(harness.clock.deadlines == [harness.clock.now.advanced(by: .seconds(2))])
        #expect(harness.events == ["open", "restore", "hook"])
        harness.clock.advance(by: .milliseconds(1_999))
        #expect(harness.events == ["open", "restore", "hook"])
        harness.clock.advance(by: .milliseconds(1))
        #expect(await install.value)
        #expect(harness.events == ["open", "restore", "hook", "exit:0"])
        releaseHook.open()
        await hookFinished.wait()
    }

    @Test func finishedHookLetsInstallExitBeforeTheDeadline() async {
        let harness = UpdaterHarness()
        let releaseHook = Gate()
        let updater = harness.makeUpdater(.init(
            beforeExitForInstall: {
                harness.events.append("hook")
                await releaseHook.wait()
                harness.events.append("hook finished")
            },
            exitHookTimeout: .seconds(7)
        ))
        #expect(await updater.refreshNow() != nil)
        let install = Task { await updater.installUpdate() }
        await harness.clock.didSleep.wait()
        #expect(harness.clock.deadlines == [harness.clock.now.advanced(by: .seconds(7))])
        releaseHook.open()
        #expect(await install.value)
        await harness.clock.didCancelSleep.wait()
        #expect(harness.events == ["open", "restore", "hook", "hook finished", "exit:0"])
    }

    @Test func acceptedHandoffFinishesWhenCallerCancelsAndDisallowsOverlappingInstalls() async {
        let harness = UpdaterHarness()
        let openStarted = Gate()
        let acceptOpen = Gate()
        harness.opener = { _ in
            openStarted.open()
            await acceptOpen.wait()
            return true
        }
        let updater = harness.makeUpdater(.init(beforeExitForInstall: { harness.events.append("hook") }))
        #expect(await updater.refreshNow() != nil)

        let install = Task { await updater.installUpdate() }
        await openStarted.wait()
        #expect(await !updater.installUpdate())
        #expect(harness.events == ["open"])
        install.cancel()
        acceptOpen.open()
        #expect(await install.value)
        #expect(harness.events == ["open", "restore", "hook", "exit:0"])
    }

    @Test func requiresACurrentReleaseAndCanOpenTheChannelPage() async {
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater()
        #expect(await !updater.installUpdate())
        harness.statusCode = 404
        #expect(await updater.refreshNow() == nil)
        #expect(await !updater.installUpdate())
        #expect(harness.events.isEmpty)

        #expect(await updater.openChannelPage())
        #expect(harness.openedURLs == [updater.channelURL])
        #expect(harness.openedURLs.first?.absoluteString == "https://ota.example.test/my-app-dev/")
        harness.opener = { _ in false }
        #expect(await !updater.openChannelPage())
        #expect(harness.events == ["open", "open"])
    }
}
