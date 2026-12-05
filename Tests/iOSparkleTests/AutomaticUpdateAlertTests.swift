#if canImport(UIKit)
import UIKit
import XCTest
@testable import iOSparkle

final class AutomaticUpdateAlertTests: XCTestCase {
    @MainActor
    func testUIKitModalTreeAndAlertActions() {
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

        let release = sampleRelease()
        let updater = IOSparkleUpdater.preview(state: .updateAvailable(release, .installable))
        let alert = AutomaticUpdateAlert.makeAlert(for: release, updater: updater)
        XCTAssertEqual(alert.preferredStyle, .alert)
        XCTAssertEqual(alert.actions.map(\.style), [.cancel, .default])
        XCTAssertEqual(alert.actions.map(\.title), [Strings()[.later], Strings()[.update]])
        XCTAssertTrue(alert.preferredAction === alert.actions.last)

        XCTAssertNotNil(IOSparkleUpdater(channelURL: updater.channelURL).automaticUpdatePresenter)
        XCTAssertNil(IOSparkleUpdater(channelURL: updater.channelURL, configuration: .init(presentsAutomaticAlert: false)).automaticUpdatePresenter)
        XCTAssertNil(IOSparkleUpdater(channelURL: updater.channelURL, configuration: .init(customUpdatePresenter: { _, _ in })).automaticUpdatePresenter)
    }
}

private final class OccludingController: UIViewController {
    var modal: UIViewController?
    var simulatesPresentation = false

    override var presentedViewController: UIViewController? { modal }
    override var isBeingPresented: Bool { simulatesPresentation }
}
#endif
