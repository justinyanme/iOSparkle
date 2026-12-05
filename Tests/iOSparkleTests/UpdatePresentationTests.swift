import Foundation
import Testing
@testable import iOSparkle

struct UpdatePresentationTests {
    @Test(arguments: [
        (["fr", "zh-TW", "en"], ["zh-Hans"], Strings.Language.zhHant),
        (["en-GB", "zh-HK"], ["zh-Hant"], .en),
        (["zh-SG"], ["en"], .zhHans),
        (["zh-HK"], [], .zhHant),
        (["zh-MO"], [], .zhHant),
        (["zh-Hant"], [], .zhHant),
        (["zh-Hans"], [], .zhHans),
        (["zh"], [], .zhHans),
        (["zh-yue-Hant-HK"], [], .zhHant),
        (["zh-Hans-TW"], [], .zhHans),
        (["zh-Hant-CN"], [], .zhHant),
        (["fr", "ja"], ["ja", "ZH_hant_HK", "en"], .zhHant),
        ([], ["zh-CN", "zh-Hant"], .zhHans),
        ([], ["en-US"], .en),
        (["Base", "de"], ["ko"], .en),
        ([], [], .en),
    ])
    func resolvesLanguage(bundle: [String], preferred: [String], expected: Strings.Language) {
        #expect(Strings.resolveLanguage(bundleLocalizations: bundle, preferredLanguages: preferred) == expected)
    }

    @Test(arguments: Strings.Language.allCases)
    func allStringsHaveTranslations(language: Strings.Language) {
        let strings = Strings(language: language)
        for key in Strings.Key.allCases {
            #expect(!strings[key].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        #expect(strings.requiresOS("18.4").contains("18.4"))
        #expect(strings.installedBuild("1.0 (100)").contains("1.0 (100)"))
    }

    @Test func formatsAlertMetadataAndNormalizesPlainTextNotes() {
        let release = sampleRelease(commit: "79806e2f2e8e", notes: "\r\n  First line  \r\n\r\nSecond line\r", size: 24_400_000)
        let size = ByteCountFormatter.string(fromByteCount: 24_400_000, countStyle: .file)
        #expect(ReleaseDisplay.alertMessage(for: release) == "1.4.0 (118) · 79806e2 · \(size)\n\nFirst line\nSecond line")
        #expect(ReleaseDisplay.metadata(for: release) == "1.4.0 (118) · 79806e2")
    }

    @Test func omitsMissingAlertFieldsWithoutLeavingSeparators() {
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease()) == "1.4.0 (118)")
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(commit: " \n ", notes: "\r\n  ")) == "1.4.0 (118)")
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(commit: "abc")) == "1.4.0 (118) · abc")
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(notes: "Notes")) == "1.4.0 (118)\n\nNotes")
        let size = ByteCountFormatter.string(fromByteCount: 50_000, countStyle: .file)
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(size: 50_000)) == "1.4.0 (118) · \(size)")
    }

    @Test func boundsAlertNotesByLinesAndWholeCharacters() {
        let sevenLines = (1...7).map { "Line \($0)" }.joined(separator: "\n")
        let sixLines = (1...6).map { "Line \($0)" }.joined(separator: "\n")
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(notes: sevenLines)) == "1.4.0 (118)\n\n\(sixLines)…")
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(notes: sixLines)) == "1.4.0 (118)\n\n\(sixLines)")
        let character = "👩🏽‍💻"
        let exact = String(repeating: character, count: 280)
        let truncated = String(repeating: character, count: 279) + "…"
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(notes: exact)) == "1.4.0 (118)\n\n\(exact)")
        #expect(ReleaseDisplay.alertMessage(for: sampleRelease(notes: exact + character)) == "1.4.0 (118)\n\n\(truncated)")
    }

    @Test func formatsFullAndShortCommitForCopying() throws {
        let commit = try #require(CommitDisplay(" 79806e2f2e8e\n"))
        #expect(commit.short == "79806e2")
        #expect(commit.full == "79806e2f2e8e")
        #expect(CommitDisplay("abc")?.short == "abc")
        #expect(CommitDisplay(nil) == nil)
        #expect(CommitDisplay(" \n ") == nil)
    }

    @Test func detectsOcclusionAnywhereInTheControllerTree() {
        struct Controller {
            var status = ModalOcclusion.Status()
            var children: [Controller] = []
        }

        func isOccluded(_ root: Controller) -> Bool {
            ModalOcclusion.isOccluded(root, children: \.children, status: \.status)
        }

        #expect(!isOccluded(Controller(children: [.init(), .init(children: [.init()])])))
        #expect(isOccluded(Controller(status: .init(hasPresentedController: true))))
        for status in [
            ModalOcclusion.Status(hasPresentedController: true),
            .init(isBeingPresented: true),
            .init(isBeingDismissed: true),
            .init(hasTransitionCoordinator: true),
        ] {
            let root = Controller(children: [.init(children: [.init()]), .init(children: [.init(status: status)])])
            #expect(isOccluded(root))
        }
    }

    @MainActor
    @Test func laterDismissesOnlyTheOfferedBuildAndUpdateStartsInstallation() async throws {
        let laterHarness = UpdaterHarness()
        let laterUpdater = laterHarness.makeUpdater()
        let offered = try #require(await laterUpdater.refreshNow())
        laterHarness.data = UpdaterHarness.feed(build: offered.build + 1)
        _ = await laterUpdater.refreshNow()

        UpdateAlertAction.later.perform(for: offered, on: laterUpdater)
        #expect(laterUpdater.dismissedBuild == offered.build)
        #expect(laterHarness.openedURLs.isEmpty)
        #expect(laterHarness.events.isEmpty)

        let updateHarness = UpdaterHarness()
        let updateUpdater = updateHarness.makeUpdater()
        let release = try #require(await updateUpdater.refreshNow())
        let install = try #require(UpdateAlertAction.update.perform(for: release, on: updateUpdater))
        await install.value
        #expect(updateUpdater.dismissedBuild == nil)
        #expect(updateHarness.openedURLs.first?.scheme == "itms-services")
        #expect(updateHarness.events == ["open", "restore", "exit:0"])
    }

    @MainActor
    @Test func automaticGatesRunBeforeTheBuiltInPresenterInspectsWindows() async {
        let harness = UpdaterHarness()
        harness.hasActiveWindowScene = true
        var windowLookups = 0

        let headless = harness.makeUpdater(.init(presentsAutomaticAlert: false))
        headless.automaticUpdatePresenter = { _, _ in windowLookups += 1 }
        headless.startAutomaticChecks()
        await waitForCheck(headless)
        #expect(headless.state.release?.build == 118)
        #expect(windowLookups == 0)
        headless.stopAutomaticChecks()

        harness.isBusy = true
        let updater = harness.makeUpdater(.init(throttleInterval: .zero, isBusy: { harness.isBusy }))
        updater.automaticUpdatePresenter = { _, _ in windowLookups += 1 }
        updater.startAutomaticChecks()
        await waitForCheck(updater)
        #expect(windowLookups == 0)

        harness.isBusy = false
        updater.dismissUpdate(build: 118)
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(windowLookups == 0)

        updater.resetDismissedUpdate()
        harness.observer?(.activated)
        await waitForCheck(updater)
        #expect(windowLookups == 1)
    }
}

func sampleRelease(build: Int = 118, commit: String? = nil, notes: String? = nil, size: Int64? = nil) -> Updater.Release {
    .init(
        bundleId: "com.example.app.dev", version: "1.4.0", build: build,
        manifestURL: URL(string: "https://ota.example.com/app-dev/manifest.plist")!,
        commit: commit, releaseNotes: notes, sizeBytes: size
    )
}
