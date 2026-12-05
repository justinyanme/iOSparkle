#if canImport(UIKit)
import SwiftUI
import UIKit

public extension View {
    /// Starts the updater when this view appears. The updater observes scene lifecycle events thereafter.
    @MainActor
    func iOSparkleUpdater(_ updater: IOSparkleUpdater) -> some View {
        onAppear { updater.startAutomaticChecks() }
    }
}

/// A three-row update section for a Host App's Settings form or list.
public struct IOSparkleDebugSection: View {
    @ObservedObject private var updater: IOSparkleUpdater

    public init(updater: IOSparkleUpdater) {
        self.updater = updater
    }

    public var body: some View {
        let strings = Strings()
        let status = DebugStatus(updater.state)
        Section {
            DebugStatusSummary(updater: updater, status: status, strings: strings)
            DebugPrimaryAction(updater: updater, status: status, strings: strings)
            NavigationLink {
                IOSparkleDebugView(updater: updater)
            } label: {
                Label(strings[.developerUpdates], systemImage: "info.circle")
            }
        } header: {
            Text(strings[.channelFeed])
        }
        .onAppear {
            guard !updater.isPreview else { return }
            Task { await updater.refreshNow() }
        }
    }
}

/// A pushable Settings screen with installed build and Channel Feed diagnostics.
public struct IOSparkleDebugView: View {
    @ObservedObject private var updater: IOSparkleUpdater
    @State private var copied: Strings.Key?
    @State private var channelOpenFailed = false

    public init(updater: IOSparkleUpdater) {
        self.updater = updater
    }

    public var body: some View {
        let strings = Strings()
        let status = DebugStatus(updater.state)
        let release = updater.state.release
        List {
            Section {
                DebugStatusSummary(updater: updater, status: status, strings: strings)
                DebugPrimaryAction(updater: updater, status: status, strings: strings)
                if status.action != .check {
                    CheckNowButton(updater: updater, strings: strings)
                        .disabled(status.action == .progress)
                }
            }

            Section {
                LabeledContent(strings[.version], value: updater.localVersion ?? strings[.unknown])
                LabeledContent(strings[.build], value: updater.localBuild.map(String.init) ?? strings[.unknown])
                LabeledContent(strings[.bundleID], value: updater.localBundleId ?? strings[.unknown])
            } header: {
                Text(strings[.localBuild])
            }

            if let release {
                Section {
                    feedRows(release, strings: strings)
                } header: {
                    Text(strings[.channelFeed])
                }
            }

            Section {
                Button {
                    Task { channelOpenFailed = !(await updater.openChannelPage()) && !updater.isPreview }
                } label: {
                    Label(strings[.openChannelPage], systemImage: "safari")
                }
                if channelOpenFailed {
                    Text(strings[.channelOpenFailed])
                        .foregroundStyle(.secondary)
                }
                LabeledContent(strings[.dismissedBuild], value: updater.dismissedBuild.map(String.init) ?? strings[.none])
                if updater.dismissedBuild != nil {
                    Button(strings[.resetDismissedUpdate]) { updater.resetDismissedUpdate() }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(strings[.developerUpdates])
        .task(id: ObjectIdentifier(updater)) {
            if !updater.isPreview, updater.state == .idle { await updater.refreshNow() }
        }
        .onChange(of: release?.commit) { _ in copied = nil }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = nil }
        }
    }

    @ViewBuilder
    private func feedRows(_ release: IOSparkleUpdater.Release, strings: Strings) -> some View {
        LabeledContent(strings[.version], value: release.version)
        LabeledContent(strings[.build], value: String(release.build))
        LabeledContent(strings[.publishedAt], value: release.publishedAt?.formatted(date: .abbreviated, time: .shortened) ?? strings[.unknown])
        LabeledContent(strings[.minimumOS], value: release.minimumOSVersion ?? strings[.none])
        LabeledContent(strings[.downloadSize], value: ReleaseDisplay.formattedSize(release.sizeBytes) ?? strings[.unknown])
        if let commit = CommitDisplay(release.commit) {
            Button {
                copy(commit.full, key: .copyFullCommit, strings: strings)
            } label: {
                LabeledContent {
                    Text(copied == .copyFullCommit ? strings[.copied] : commit.short)
                        .font(copied == .copyFullCommit ? .body : .body.monospaced())
                } label: {
                    Label(strings[.commit], systemImage: "doc.on.doc")
                }
            }
            .accessibilityLabel(strings[.copyFullCommit])
            .accessibilityValue(copied == .copyFullCommit ? strings[.copied] : commit.short)
            if commit.short != commit.full {
                Button(copied == .copyShortCommit ? strings[.copied] : strings[.copyShortCommit]) {
                    copy(commit.short, key: .copyShortCommit, strings: strings)
                }
            }
        } else {
            LabeledContent(strings[.commit], value: strings[.unknown])
        }
    }

    private func copy(_ value: String, key: Strings.Key, strings: Strings) {
        UIPasteboard.general.string = value
        copied = key
        UIAccessibility.post(notification: .announcement, argument: strings[.copied])
    }
}

/// A UIKit host for the secondary Settings screen. Push it on a navigation controller.
public final class IOSparkleDebugViewController: UIViewController {
    private let host: UIHostingController<IOSparkleDebugView>

    public init(updater: IOSparkleUpdater) {
        host = UIHostingController(rootView: IOSparkleDebugView(updater: updater))
        super.init(nibName: nil, bundle: nil)
        title = Strings()[.developerUpdates]
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("Use init(updater:) to create an IOSparkleDebugViewController.")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }
}

private struct DebugStatusSummary: View {
    let updater: IOSparkleUpdater
    let status: DebugStatus
    let strings: Strings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings[status.title])
                .font(.headline)
                .foregroundStyle(.primary)
            if let release = updater.state.release {
                Text(ReleaseDisplay.metadata(for: release))
                    .monospacedDigit()
            }
            if status == .upToDate, let version = updater.localVersion, let build = updater.localBuild {
                Text(strings.installedBuild(ReleaseDisplay.versionBuild(version, build)))
                    .monospacedDigit()
            }
            switch status.action {
            case .check, .install:
                Text(status.detail(in: strings))
            case .disabled, .progress:
                EmptyView()
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

private struct DebugPrimaryAction: View {
    let updater: IOSparkleUpdater
    let status: DebugStatus
    let strings: Strings

    var body: some View {
        switch status.action {
        case .progress:
            HStack {
                ProgressView()
                    .accessibilityHidden(true)
                Text(status.detail(in: strings))
                    .foregroundStyle(.secondary)
            }
        case let .install(title):
            Button {
                Task { await updater.installUpdate() }
            } label: {
                Label(strings[title], systemImage: title == .reinstall ? "arrow.clockwise" : "arrow.down.circle")
            }
        case .disabled:
            Button {} label: {
                Label(status.detail(in: strings), systemImage: "exclamationmark.circle")
            }
            .disabled(true)
        case .check:
            CheckNowButton(updater: updater, strings: strings)
        }
    }
}

private struct CheckNowButton: View {
    let updater: IOSparkleUpdater
    let strings: Strings

    var body: some View {
        Button {
            Task { await updater.refreshNow() }
        } label: {
            Label(strings[.checkNow], systemImage: "arrow.clockwise")
        }
    }
}
#endif
