import Foundation
import Testing
@testable import iOSparkle

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct UpdaterCancellationTests {
    @Test(arguments: [Updater.Environment.SceneLifecycle.Event.deactivated, .enteredBackground])
    func leavingTheForegroundCancelsInFlightChecks(event: Updater.Environment.SceneLifecycle.Event) async throws {
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater()
        let previousRelease = try #require(await updater.refreshNow())
        let started = Gate()
        let resume = Gate()
        let returned = Gate()
        harness.fetch = { request in
            started.open()
            await resume.wait()
            #expect(Task.isCancelled)
            returned.open()
            return (UpdaterHarness.feed(build: 119), UpdaterHarness.response(to: request))
        }

        updater.startAutomaticChecks()
        harness.observer?(.activated)
        await started.wait()
        #expect(updater.state == .checking)
        harness.observer?(event)
        #expect(updater.state == .updateAvailable(previousRelease, .installable))
        resume.open()
        await returned.wait()
    }

    @Test func manualRefreshReplacesAnInFlightCheckEvenIfCancellationIsIgnored() async throws {
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater()
        let started = Gate()
        let resume = Gate()
        let returned = Gate()
        harness.fetch = { request in
            started.open()
            await resume.wait()
            #expect(Task.isCancelled)
            returned.open()
            return (UpdaterHarness.feed(build: 116), UpdaterHarness.response(to: request))
        }

        let first = Task { await updater.refreshNow() }
        await started.wait()
        #expect(updater.state == .checking)
        harness.fetch = nil
        let release = try #require(await updater.refreshNow())
        #expect(await first.value == nil)
        #expect(release.build == 118)
        #expect(updater.state == .updateAvailable(release, .installable))
        resume.open()
        await returned.wait()
        #expect(updater.state == .updateAvailable(release, .installable))
    }

    @Test func cancellingManualCallerRestoresPreviousStateWhileHeadersAreSuspended() async {
        let harness = UpdaterHarness()
        let started = Gate()
        let resume = Gate()
        let returned = Gate()
        let updater = harness.makeUpdater(.init(feedHeaders: {
            await started.open()
            await resume.wait()
            #expect(Task.isCancelled)
            await returned.open()
            return ["Authorization": "Bearer example"]
        }))
        let check = Task { await updater.refreshNow() }
        await started.wait()
        #expect(updater.state == .checking)
        check.cancel()
        #expect(await check.value == nil)
        #expect(updater.state == .idle)
        #expect(harness.requests.isEmpty)
        resume.open()
        await returned.wait()
        #expect(harness.requests.isEmpty)
    }

    @Test(arguments: [false, true])
    func stoppingOrReleasingTheUpdaterRemovesObserversAndCancelsAutomaticWork(releaseUpdater: Bool) async {
        let harness = UpdaterHarness()
        let started = Gate()
        let resume = Gate()
        let returned = Gate()
        harness.fetch = { request in
            started.open()
            await resume.wait()
            #expect(Task.isCancelled)
            returned.open()
            return (UpdaterHarness.feed(), UpdaterHarness.response(to: request))
        }
        var updater: Updater? = harness.makeUpdater()
        updater?.startAutomaticChecks()
        harness.observer?(.activated)
        await started.wait()
        if releaseUpdater {
            updater = nil
        } else {
            updater?.stopAutomaticChecks()
            #expect(updater?.state == .idle)
        }
        #expect(harness.observer == nil)
        resume.open()
        await returned.wait()
    }
}
