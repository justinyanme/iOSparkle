#if canImport(UIKit)
import Combine
import SwiftUI
import UIKit
import XCTest
@testable import iOSparkle

final class IOSparkleDebugViewsTests: XCTestCase {
    @MainActor
    func testDebugViewControllerEmbedsHostingControllerWithEdgeConstraints() {
        let release = sampleRelease(
            commit: "79806e2f2e8e",
            notes: "Release notes",
            size: 24_400_000
        )
        let updater = IOSparkleUpdater.preview(
            state: .updateAvailable(release, .installable),
            dismissedBuild: release.build
        )
        let controller = IOSparkleDebugViewController(updater: updater)

        XCTAssertEqual(controller.title, Strings()[.developerUpdates])
        XCTAssertTrue(controller.children.isEmpty)

        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.children.count, 1)
        let host = controller.children.first as? UIHostingController<IOSparkleDebugView>
        XCTAssertNotNil(host)
        XCTAssertTrue(host?.view.superview === controller.view)
        XCTAssertEqual(host?.view.translatesAutoresizingMaskIntoConstraints, false)

        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        XCTAssertEqual(host?.view.frame, controller.view.bounds)
    }

    @MainActor
    func testDebugSectionAndDebugViewLayoutAcrossPreviewStates() {
        let fullRelease = IOSparkleUpdater.Release(
            bundleId: "com.example.app.dev",
            version: "1.4.0",
            build: 118,
            manifestURL: URL(string: "https://ota.example.com/app-dev/manifest.plist")!,
            publishedAt: Date(timeIntervalSince1970: 1_760_000_000),
            commit: "79806e2f2e8e",
            minimumOSVersion: "17.0",
            releaseNotes: "Fixes and improvements",
            sizeBytes: 24_400_000,
            sha256: "abcdef"
        )
        let shortCommitRelease = sampleRelease(build: 119, commit: "abc123")
        let noCommitRelease = sampleRelease(build: 120)

        let states: [IOSparkleUpdater.State] = [
            .idle,
            .checking,
            .updateAvailable(fullRelease, .installable),
            .updateAvailable(shortCommitRelease, .incompatibleOS(minimumVersion: "18.4")),
            .updateAvailable(noCommitRelease, .simulatorUnsupported),
            .upToDate(fullRelease, .installable),
            .upToDate(nil, .installable),
            .unavailable,
        ]

        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        for state in states {
            let updater = IOSparkleUpdater.preview(state: state, dismissedBuild: state.release?.build)

            let sectionHost = UIHostingController(rootView: NavigationStack {
                List {
                    IOSparkleDebugSection(updater: updater)
                }
            })
            sectionHost.loadViewIfNeeded()
            sectionHost.view.frame = bounds
            sectionHost.view.layoutIfNeeded()
            XCTAssertEqual(sectionHost.view.frame, bounds)

            let detailHost = UIHostingController(rootView: NavigationStack {
                IOSparkleDebugView(updater: updater)
            })
            detailHost.loadViewIfNeeded()
            detailHost.view.frame = bounds
            detailHost.view.layoutIfNeeded()
            XCTAssertEqual(detailHost.view.frame, bounds)

            if updater.dismissedBuild != nil {
                updater.resetDismissedUpdate()
                XCTAssertNil(updater.dismissedBuild)
                detailHost.view.setNeedsLayout()
                detailHost.view.layoutIfNeeded()
            }
        }
    }

    @MainActor
    func testDebugViewsAndModifierHostWithLiveHarnessUpdater() async {
        let harness = UpdaterHarness()
        let updater = harness.makeUpdater()
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)

        let modifiedHost = UIHostingController(rootView: Text("Host App").iOSparkleUpdater(updater))
        modifiedHost.loadViewIfNeeded()
        modifiedHost.view.frame = bounds
        modifiedHost.view.layoutIfNeeded()
        XCTAssertEqual(modifiedHost.view.frame, bounds)

        let sectionHost = UIHostingController(rootView: NavigationStack {
            Form {
                IOSparkleDebugSection(updater: updater)
            }
        })
        sectionHost.loadViewIfNeeded()
        sectionHost.view.frame = bounds
        sectionHost.view.layoutIfNeeded()

        let release = await updater.refreshNow()
        XCTAssertEqual(release?.build, 118)

        let debugVC = IOSparkleDebugViewController(updater: updater)
        debugVC.loadViewIfNeeded()
        debugVC.view.frame = bounds
        debugVC.view.layoutIfNeeded()
        XCTAssertEqual(debugVC.children.count, 1)
        XCTAssertEqual(debugVC.children.first?.view.frame, bounds)
    }

    @MainActor
    func testSceneLifecycleNotificationFilteringAndCancellation() {
        final class FakeScene: Sendable {
            let isWindow: Bool
            init(isWindow: Bool) { self.isWindow = isWindow }
        }
        @MainActor
        final class Recorder {
            var otherActive = false
            var excludedScenes: [ObjectIdentifier] = []
            var received: [IOSparkleUpdater.Environment.SceneLifecycle.Event] = []
        }

        let center = NotificationCenter()
        let activated = Notification.Name("IOSparkleDebugViewsTests.activated")
        let deactivated = Notification.Name("IOSparkleDebugViewsTests.deactivated")
        let backgrounded = Notification.Name("IOSparkleDebugViewsTests.backgrounded")
        let names: [(Notification.Name, IOSparkleUpdater.Environment.SceneLifecycle.Event)] = [
            (activated, .activated),
            (deactivated, .deactivated),
            (backgrounded, .enteredBackground),
        ]

        let windowA = FakeScene(isWindow: true)
        let windowB = FakeScene(isWindow: true)
        let nonWindow = FakeScene(isWindow: false)
        let recorder = Recorder()

        var cancellable = IOSparkleUpdater.Environment.SceneLifecycle.observeNotifications(
            center: center,
            names: names,
            windowScenesOnly: true,
            isWindowScene: { (scene: FakeScene) in scene.isWindow },
            otherActiveSceneExists: { scene in
                recorder.excludedScenes.append(ObjectIdentifier(scene))
                return recorder.otherActive
            },
            receive: { recorder.received.append($0) }
        )

        // Non-matching object types and nil are ignored.
        center.post(name: activated, object: nil)
        center.post(name: activated, object: NSObject())
        // Non-window scene is ignored when windowScenesOnly == true.
        center.post(name: activated, object: nonWindow)
        XCTAssertTrue(recorder.received.isEmpty)

        // Activated is delivered even when another active scene exists.
        recorder.otherActive = true
        center.post(name: activated, object: windowA)
        XCTAssertEqual(recorder.received, [.activated])

        // Deactivated and enteredBackground are suppressed while another active scene exists.
        center.post(name: deactivated, object: windowA)
        center.post(name: backgrounded, object: windowA)
        XCTAssertEqual(recorder.received, [.activated])
        XCTAssertEqual(recorder.excludedScenes, [ObjectIdentifier(windowA), ObjectIdentifier(windowA)])

        // Once no other active scene exists, deactivated and enteredBackground are delivered.
        recorder.otherActive = false
        center.post(name: deactivated, object: windowB)
        center.post(name: backgrounded, object: windowB)
        XCTAssertEqual(recorder.received, [.activated, .deactivated, .enteredBackground])
        XCTAssertEqual(recorder.excludedScenes.suffix(2), [ObjectIdentifier(windowB), ObjectIdentifier(windowB)])

        // Cancelling removes all observers cleanly.
        cancellable.cancel()
        center.post(name: activated, object: windowA)
        center.post(name: deactivated, object: windowA)
        center.post(name: backgrounded, object: windowA)
        XCTAssertEqual(recorder.received, [.activated, .deactivated, .enteredBackground])

        // When windowScenesOnly == false, non-window scenes are observed too.
        recorder.received.removeAll()
        cancellable = IOSparkleUpdater.Environment.SceneLifecycle.observeNotifications(
            center: center,
            names: names,
            windowScenesOnly: false,
            isWindowScene: { (scene: FakeScene) in scene.isWindow },
            otherActiveSceneExists: { _ in false },
            receive: { recorder.received.append($0) }
        )
        center.post(name: activated, object: nonWindow)
        center.post(name: deactivated, object: nonWindow)
        center.post(name: backgrounded, object: NSObject())
        XCTAssertEqual(recorder.received, [.activated, .deactivated])
        cancellable.cancel()

        // Live UIKit scene lifecycle subscribes and cancels without touching UIApplication.shared.
        let liveObservation = IOSparkleUpdater.Environment.SceneLifecycle.live(windowScenesOnly: true).observe { _ in }
        liveObservation.cancel()
    }
}
#endif
