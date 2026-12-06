import Foundation

struct CommitDisplay {
    let full: String
    var short: String { String(full.prefix(7)) }

    init?(_ commit: String?) {
        guard let commit = commit?.trimmingCharacters(in: .whitespacesAndNewlines), !commit.isEmpty else { return nil }
        full = commit
    }
}

enum ReleaseDisplay {
    static func versionBuild(_ version: String, _ build: Int) -> String {
        "\(version) (\(build))"
    }

    static func formattedSize(_ size: Int64?) -> String? {
        size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }

    static func metadata(for release: IOSparkleUpdater.Release, includingSize: Bool = false) -> String {
        [
            versionBuild(release.version, release.build),
            CommitDisplay(release.commit)?.short,
            includingSize ? formattedSize(release.sizeBytes) : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    static func alertMessage(for release: IOSparkleUpdater.Release) -> String {
        let metadata = metadata(for: release, includingSize: true)
        guard let notes = release.releaseNotes else { return metadata }
        let lines = notes.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(7)
        let text = lines.prefix(6).joined(separator: "\n")
        guard !text.isEmpty else { return metadata }
        let truncated = lines.count > 6 || text.count > 280
        let paragraph = truncated
            ? String(text.prefix(279)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            : text
        return "\(metadata)\n\n\(paragraph)"
    }
}

enum UpdateAlertAction {
    case later, update

    var title: Strings.Key { self == .later ? .later : .update }

    @MainActor
    @discardableResult
    func perform(for release: IOSparkleUpdater.Release, on updater: IOSparkleUpdater) -> Task<Void, Never>? {
        switch self {
        case .later:
            updater.dismissUpdate(build: release.build)
            return nil
        case .update:
            return Task { @MainActor in _ = await updater.installUpdate() }
        }
    }
}

enum ModalOcclusion {
    struct Status {
        var hasPresentedController = false
        var isBeingPresented = false
        var isBeingDismissed = false
        var hasTransitionCoordinator = false

        var blocksPresentation: Bool {
            hasPresentedController || isBeingPresented || isBeingDismissed || hasTransitionCoordinator
        }
    }

    static func isOccluded<Controller>(
        _ root: Controller, children: (Controller) -> [Controller], status: (Controller) -> Status
    ) -> Bool {
        // A presented controller already blocks the entire tree, including its presented subtree.
        status(root).blocksPresentation || children(root).contains { isOccluded($0, children: children, status: status) }
    }
}

#if canImport(UIKit)
import UIKit

@MainActor
enum AutomaticUpdateAlert {
    static func present(_ release: IOSparkleUpdater.Release, on updater: IOSparkleUpdater) {
        guard let window = activeWindow(), let root = window.rootViewController,
              root.viewIfLoaded?.window === window, !isOccluded(root) else { return }
        root.present(makeAlert(for: release, updater: updater), animated: true)
    }

    private static func activeWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .filter { $0.windowLevel == .normal && !$0.isHidden && $0.alpha > 0 && $0.rootViewController != nil }
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    static func isOccluded(_ root: UIViewController) -> Bool {
        ModalOcclusion.isOccluded(root, children: \.children) { controller in
            .init(
                hasPresentedController: controller.presentedViewController != nil,
                isBeingPresented: controller.isBeingPresented,
                isBeingDismissed: controller.isBeingDismissed,
                hasTransitionCoordinator: controller.transitionCoordinator != nil
            )
        }
    }

    static func makeAlert(
        for release: IOSparkleUpdater.Release,
        updater: IOSparkleUpdater,
        makeAction: (String, UIAlertAction.Style, @escaping @MainActor (UIAlertAction) -> Void) -> UIAlertAction = { title, style, handler in
            UIAlertAction(title: title, style: style) { action in
                MainActor.assumeIsolated { handler(action) }
            }
        }
    ) -> UIAlertController {
        let strings = Strings()
        let alert = UIAlertController(
            title: strings[.updateAvailable], message: ReleaseDisplay.alertMessage(for: release), preferredStyle: .alert
        )
        let later = UpdateAlertAction.later
        let update = UpdateAlertAction.update
        alert.addAction(makeAction(strings[later.title], .cancel) { [weak updater] _ in
            guard let updater else { return }
            later.perform(for: release, on: updater)
        })
        let updateAction = makeAction(strings[update.title], .default) { [weak updater] _ in
            guard let updater else { return }
            update.perform(for: release, on: updater)
        }
        alert.addAction(updateAction)
        alert.preferredAction = updateAction
        return alert
    }
}
#endif
