#if canImport(UIKit)
import UIKit
import XCTest
@testable import iOSparkle

final class AutomaticUpdateAlertTests: XCTestCase {
    @MainActor
    func testUIKitModalTreeAndAlertFormatting() {
        let root = UIViewController()
        let container = UIViewController()
        let leaf = OccludingController()
        root.addChild(container)
        container.addChild(leaf)
        XCTAssertFalse(AutomaticUpdateAlert.isOccluded(root))

        leaf.modal = UIViewController()
        XCTAssertTrue(AutomaticUpdateAlert.isOccluded(root))
        leaf.modal = nil

        leaf.simulatesPresentation = true
        XCTAssertTrue(AutomaticUpdateAlert.isOccluded(root))
        leaf.simulatesPresentation = false

        leaf.simulatesDismissal = true
        XCTAssertTrue(AutomaticUpdateAlert.isOccluded(root))
        leaf.simulatesDismissal = false
        XCTAssertFalse(AutomaticUpdateAlert.isOccluded(root))

        let release = sampleRelease(
            commit: "79806e2f2e8e",
            notes: "  First line \n\nSecond line ",
            size: 12_345_678
        )
        let updater = IOSparkleUpdater.preview(state: .updateAvailable(release, .installable))
        let alert = AutomaticUpdateAlert.makeAlert(for: release, updater: updater)
        XCTAssertEqual(alert.preferredStyle, .alert)
        XCTAssertEqual(alert.title, Strings()[.updateAvailable])
        XCTAssertEqual(alert.message, ReleaseDisplay.alertMessage(for: release))
        XCTAssertEqual(alert.actions.map(\.style), [.cancel, .default])
        XCTAssertEqual(alert.actions.map(\.title), [Strings()[.later], Strings()[.update]])
        XCTAssertTrue(alert.preferredAction === alert.actions.last)

        XCTAssertNotNil(IOSparkleUpdater(channelURL: updater.channelURL).automaticUpdatePresenter)
        XCTAssertNil(IOSparkleUpdater(channelURL: updater.channelURL, configuration: .init(presentsAutomaticAlert: false)).automaticUpdatePresenter)
        XCTAssertNil(IOSparkleUpdater(channelURL: updater.channelURL, configuration: .init(customUpdatePresenter: { _, _ in })).automaticUpdatePresenter)
    }

    @MainActor
    func testAlertLaterAndUpdateActionHandlers() async throws {
        let laterHarness = UpdaterHarness()
        let laterUpdater = laterHarness.makeUpdater()
        let offeredResult = await laterUpdater.refreshNow()
        let offered = try XCTUnwrap(offeredResult)
        laterHarness.data = UpdaterHarness.feed(build: offered.build + 1)
        _ = await laterUpdater.refreshNow()

        var laterCaptured: [(action: UIAlertAction, handler: @MainActor (UIAlertAction) -> Void)] = []
        let laterAlert = AutomaticUpdateAlert.makeAlert(for: offered, updater: laterUpdater) { title, style, handler in
            let action = UIAlertAction(title: title, style: style) { action in
                MainActor.assumeIsolated { handler(action) }
            }
            laterCaptured.append((action, handler))
            return action
        }
        XCTAssertEqual(laterAlert.actions.count, 2)
        let cancelEntry = try XCTUnwrap(laterCaptured.first { $0.action.style == .cancel })
        cancelEntry.handler(cancelEntry.action)
        XCTAssertEqual(laterUpdater.dismissedBuild, offered.build)
        XCTAssertTrue(laterHarness.openedURLs.isEmpty)
        XCTAssertTrue(laterHarness.events.isEmpty)

        let updateHarness = UpdaterHarness()
        let exitHookReached = Gate()
        let updateUpdater = updateHarness.makeUpdater(.init(beforeExitForInstall: {
            exitHookReached.open()
        }))
        let releaseResult = await updateUpdater.refreshNow()
        let release = try XCTUnwrap(releaseResult)

        var updateCaptured: [(action: UIAlertAction, handler: @MainActor (UIAlertAction) -> Void)] = []
        let updateAlert = AutomaticUpdateAlert.makeAlert(for: release, updater: updateUpdater) { title, style, handler in
            let action = UIAlertAction(title: title, style: style) { action in
                MainActor.assumeIsolated { handler(action) }
            }
            updateCaptured.append((action, handler))
            return action
        }
        XCTAssertEqual(updateAlert.actions.count, 2)
        let defaultEntry = try XCTUnwrap(updateCaptured.first { $0.action.style == .default })
        defaultEntry.handler(defaultEntry.action)
        await exitHookReached.wait()
        for _ in 0..<100 where !updateHarness.events.contains("exit:0") {
            await Task.yield()
        }

        XCTAssertNil(updateUpdater.dismissedBuild)
        XCTAssertEqual(updateHarness.openedURLs.first?.scheme, "itms-services")
        XCTAssertEqual(updateHarness.events, ["open", "restore", "exit:0"])
    }
}

private final class OccludingController: UIViewController {
    var modal: UIViewController?
    var simulatesPresentation = false
    var simulatesDismissal = false

    override var presentedViewController: UIViewController? { modal }
    override var isBeingPresented: Bool { simulatesPresentation }
    override var isBeingDismissed: Bool { simulatesDismissal }
}
#endif
