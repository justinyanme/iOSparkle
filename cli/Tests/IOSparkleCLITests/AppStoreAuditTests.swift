import Foundation
import Testing
@testable import IOSparkleCLICore

struct AppStoreAuditTests {
    @Test func acceptsUnsignedArchiveWithCleanSymbols() async throws {
        let work = try TestDirectory()
        let (archive, app) = try work.makeAuditArchive()
        let dwarf = try makeDWARF(in: archive.appendingPathComponent("dSYMs/Example.dSYM"))
        try writePlist(["LSApplicationQueriesSchemes": ["https"]], to: app.appendingPathComponent("Info.plist"))

        let report = try await audit(archive, symbols: StubSymbols([
            dwarf.lastPathComponent: .init(raw: "_$s4Host6UpdateV", demangled: "Host.NotiOSparkle.Example"),
        ])).report(exit: 0, type: "xcarchive")
        report.expectOnly()
        #expect(report.artifactPath == archive.standardizedFileURL.path)
        #expect(report.advisories.isEmpty)
    }

    @Test func acceptsIPAWithAppStoreDistributionProfileAndMissingDSYMAdvisory() async throws {
        let work = try TestDirectory()
        let fields: [String: Any] = ["Entitlements": ["get-task-allow": false]]
        let ipa = try work.makeIPA(build: "1")
        let result = await Command.execute(["audit-appstore", ipa.path, "--json"], profileDecoder: TestProfile(fields: fields))
        let report = try result.report(exit: 0, type: "ipa")
        report.expectOnly(advisory: "dsymSymbols")
        #expect(report.advisories.count == 1)
        #expect(report.advisories.first?.contains(".xcarchive in CI") == true)
        #expect(report.checks["dsymSymbols"]?.findings.first?.message.contains("No companion dSYM") == true)
    }

    @Test func acceptsPathsAndPrintsAllChecksInHumanOutput() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example App=Release.app"))
        let absolute = app.path
        let current = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let upToRoot = Array(repeating: "..", count: current.pathComponents.count - 1).joined(separator: "/")
        let relative = upToRoot + absolute
        let arguments = [
            [absolute, "--json"],
            [relative, "--json"],
            ["--path", absolute, "--json"],
            ["--path=\(absolute)", "--json"],
            ["--json", "--", relative],
        ]
        for args in arguments {
            let report = try await Command.execute(["audit-appstore"] + args).report(exit: 0, type: "app")
            report.expectOnly(advisory: "dsymSymbols")
        }

        let result = await Command.execute(["audit-appstore", absolute])
        #expect(result.exitCode == 0)
        #expect(result.stdout.contains("App Store Audit passed"))
        for label in ["✓ Bundle tree", "✓ Info.plist", "✓ Mach-O", "⚠ dSYM", "✓ Provisioning"] {
            #expect(result.stdout.contains(label))
        }
        let dashPath = Options(["--json", "--", "-Release.app"], command: .auditAppStore)
        #expect(try dashPath.required("--path") == "-Release.app")
    }

    @Test(arguments: [
        [], [""], ["--json"], ["--typo"], ["--path"], ["--path", "--json"],
        ["--unknown", "Host.app"], ["Host.app", "--unknown"], ["Host.app", "--path", "Other.app"],
        ["Host.app", "Other.app"], ["--", "--json", "Host.app"],
    ])
    func rejectsInvalidArguments(_ arguments: [String]) async {
        let result = await Command.execute(["audit-appstore"] + arguments)
        #expect(result.exitCode == 64)
        #expect(result.stderr?.isEmpty == false)
    }

    @Test func rejectsMissingMalformedAndAmbiguousArtifacts() async throws {
        let work = try TestDirectory()
        let archive = work.url.appendingPathComponent("Example.xcarchive")
        let applications = archive.appendingPathComponent("Products/Applications")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        let missing = await audit(work.url.appendingPathComponent("Missing.app"))
        try missing.expectFailure("Missing.app")
        let empty = await audit(archive)
        try empty.expectFailure("found 0")
        try makeApp(at: applications.appendingPathComponent("One.app"))
        try makeApp(at: applications.appendingPathComponent("Two.app"))
        let ambiguous = await audit(archive)
        try ambiguous.expectFailure("found 2")

        let ipa = work.url.appendingPathComponent("Invalid.ipa")
        try Data("Not a ZIP".utf8).write(to: ipa)
        let malformed = await audit(ipa)
        try malformed.expectFailure("Unpack IPA failed")

        let payload = work.url.appendingPathComponent("Payload")
        try makeApp(at: payload.appendingPathComponent("One.app"))
        try makeApp(at: payload.appendingPathComponent("Two.app"))
        let ambiguousIPA = try zipIPA(in: work.url, entries: ["Payload"])
        try await audit(ambiguousIPA).expectFailure("found 2")
    }

    @Test func findsForbiddenNamesInDirectoriesFilesAndSymlinks() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        let names = [
            "Frameworks/IoSparkle.framework",
            "Watch/Watch.app/PlugIns/Watch.appex/iOSparkle_foo.bundle",
            "\u{0301}Extensions/Extra.appex/iosPARKLE.txt",
            "Resources/symlink-iOSparkle",
            "Resources/iOSparkle\u{0301}.bundle",
            "Frameworks/\u{0130}OSparkle.framework",
            "Resources/ｉＯＳｐａｒｋｌｅ.bundle",
        ]
        for name in names.prefix(2) {
            try FileManager.default.createDirectory(at: app.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let file = app.appendingPathComponent(names[2])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        let link = app.appendingPathComponent(names[3])
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../Info.plist")
        for name in names.dropFirst(4) {
            try FileManager.default.createDirectory(at: app.appendingPathComponent(name), withIntermediateDirectories: true)
        }

        let report = try await audit(app).report(exit: 1, type: "app")
        report.expectOnly(failures: ["bundleTree"], advisory: "dsymSymbols")
        #expect(Set(report.checks["bundleTree"]?.findings.compactMap(\.path) ?? []) == Set(names))
        let human = await Command.execute(["audit-appstore", app.path])
        #expect(human.exitCode == 1)
        #expect(human.stdout.contains("✗ Bundle tree [fail]"))
        #expect(human.stdout.contains("Remove it from the App Store build"))
    }

    @Test func checksInputAppNameBeforeResolvingSymlinks() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Clean.app"))
        let alias = work.url.appendingPathComponent("iOSparkle.app")
        try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: app.lastPathComponent)

        let report = try await audit(alias).report(exit: 1, type: "app")
        report.expectOnly(failures: ["bundleTree"], advisory: "dsymSymbols")
        #expect(report.artifactPath == alias.path)
        #expect(report.checks["bundleTree"]?.findings.compactMap(\.path) == ["iOSparkle.app"])
    }

    @Test(arguments: [false, true])
    func rejectsEscapingDanglingAndLoopingBundleSymlinks(_ packed: Bool) async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Payload/Example.app"))
        let support = work.url.appendingPathComponent("Support")
        try writePlist(["LSApplicationQueriesSchemes": ["itms-services"]],
                       to: support.appendingPathComponent("Share.appex/Info.plist"))
        try thinMachO(magic: 0xFEEDFACF, payload: "download-manifest").write(to: support.appendingPathComponent("Example"))
        try FileManager.default.createDirectory(at: support.appendingPathComponent("iOSparkle.framework"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("PlugIns"), withIntermediateDirectories: true)
        let links = [
            "Example": "../../Support/Example",
            "PlugIns/Share.appex": "../../../Support/Share.appex",
            "Helper": "../../Support/iOSparkle.framework",
            "Dangling": "Missing",
            "LoopA": "LoopB",
            "LoopB": "LoopA",
            "BundleRoot": ".",
        ]
        for (name, destination) in links {
            try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent(name).path,
                                                       withDestinationPath: destination)
        }

        let artifact = packed ? try zipIPA(in: work.url, entries: ["Payload", "Support"]) : app
        let report = try await audit(artifact).report(exit: 1, type: packed ? "ipa" : "app")
        report.expectOnly(failures: ["bundleTree"], advisory: "dsymSymbols")
        let findings = try #require(report.checks["bundleTree"]?.findings)
        #expect(Set(findings.compactMap(\.path)) == Set(links.keys))
        for name in ["Example", "PlugIns/Share.appex", "Helper", "BundleRoot"] {
            #expect(findings.contains { $0.path == name && $0.message.contains("strictly inside the app bundle") })
        }
        for name in ["Dangling", "LoopA", "LoopB"] {
            #expect(findings.contains { $0.path == name && $0.message.contains("Could not verify symbolic link containment") })
        }
        #expect(findings.contains { $0.path == "Helper" && $0.message.contains("contains iOSparkle") })
    }

    @Test(arguments: [false, true])
    func allowsVersionedFrameworkSymlinksAndScansTheBinaryOnce(_ packed: Bool) async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Payload/Example.app"))
        let framework = app.appendingPathComponent("Frameworks/Utility.framework")
        try writePlist(["CFBundleIdentifier": "com.example.utility"],
                       to: framework.appendingPathComponent("Versions/A/Resources/Info.plist"))
        let binaryPath = "Frameworks/Utility.framework/Versions/A/Utility"
        let binary = app.appendingPathComponent(binaryPath)
        try thinMachO(magic: 0xFEEDFACF).write(to: binary)
        for (name, destination) in [
            ("Versions/Current", "A"),
            ("Resources", "Versions/Current/Resources"),
            ("Utility", "Versions/Current/Utility"),
        ] {
            try FileManager.default.createSymbolicLink(atPath: framework.appendingPathComponent(name).path,
                                                       withDestinationPath: destination)
        }

        let type = packed ? "ipa" : "app"
        let cleanArtifact = packed ? try zipIPA(in: work.url, entries: ["Payload"]) : app
        let clean = try await audit(cleanArtifact).report(exit: 0, type: type)
        clean.expectOnly(advisory: "dsymSymbols")

        try thinMachO(magic: 0xFEEDFACF, payload: "download-manifest").write(to: binary)
        let leakyArtifact = packed ? try zipIPA(in: work.url, entries: ["Payload"], name: "Leaky.ipa") : app
        let failed = try await audit(leakyArtifact).report(exit: 1, type: type)
        failed.expectOnly(failures: ["machOBytes"], advisory: "dsymSymbols")
        let findings = try #require(failed.checks["machOBytes"]?.findings)
        #expect(findings.count == 1)
        #expect(findings.first?.path == binaryPath)
        #expect(findings.first?.hitCount == 1)
    }

    @Test func scansRootAndNestedBinaryAndXMLPlists() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        let plistPaths = [
            "Info.plist",
            "PlugIns/Example.appex/Info.plist",
            "Frameworks/Utility.framework/Versions/A/Resources/Info.plist",
            "\u{0301}Resources/Images.bundle/Info.plist",
        ]
        for (index, path) in plistPaths.enumerated() {
            let fields: [String: Any] = index.isMultiple(of: 2)
                ? ["LSApplicationQueriesSchemes": ["https", "ItMs-SeRvIcEs"]]
                : ["CFBundleURLTypes": [["CFBundleURLSchemes": ["myapp"]], ["CFBundleURLSchemes": ["ITMS-SERVICES"]]]]
            try writePlist(fields, to: app.appendingPathComponent(path), format: index.isMultiple(of: 2) ? .binary : .xml)
        }

        let report = try await audit(app).report(exit: 1, type: "app")
        report.expectOnly(failures: ["infoPlist"], advisory: "dsymSymbols")
        let findings = try #require(report.checks["infoPlist"]?.findings)
        #expect(Set(findings.compactMap(\.path)) == Set(plistPaths))
        #expect(findings.contains { $0.path == "Info.plist" && $0.message.contains("LSApplicationQueriesSchemes") })
        #expect(findings.contains { $0.path == plistPaths[1] && $0.message.contains("CFBundleURLTypes/CFBundleURLSchemes") })
    }

    @Test func failsClosedOnMissingRootAndCorruptNestedPlists() async throws {
        let work = try TestDirectory()
        let app = work.url.appendingPathComponent("Example.app")
        let extensionBundle = app.appendingPathComponent("PlugIns/Example.appex")
        try FileManager.default.createDirectory(at: extensionBundle, withIntermediateDirectories: true)
        try Data("corrupt plist".utf8).write(to: extensionBundle.appendingPathComponent("Info.plist"))
        let report = try await audit(app).report(exit: 1, type: "app")
        report.expectOnly(failures: ["infoPlist"], advisory: "dsymSymbols")
        #expect(Set(report.checks["infoPlist"]?.findings.compactMap(\.path) ?? []) == [
            "Info.plist", "PlugIns/Example.appex/Info.plist",
        ])
    }

    @Test func countsRawMarkersInStrippedThinAndUniversalMachOAcrossChunks() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        var thin = thinMachO(magic: 0xFEEDFACF)
        let chunkBoundary = 256 * 1024
        thin.append(Data(repeating: 0, count: chunkBoundary - thin.count - 14))
        thin.append(contentsOf: "iOSpArKle".utf8) // Entirely inside the overlap and the first chunk.
        thin.append(Data(repeating: 0, count: 3))
        thin.append(contentsOf: "IOSparkle\0itMS-Services://\0IOSPARKLE".utf8) // The second hit straddles the boundary.
        try thin.write(to: app.appendingPathComponent("Example.noexec"))

        let fatPath = "PlugIns/Aux.appex/aux.data"
        let extensionBundle = app.appendingPathComponent("PlugIns/Aux.appex")
        try FileManager.default.createDirectory(at: extensionBundle, withIntermediateDirectories: true)
        let arm64 = thinMachO(magic: 0xCFFAEDFE, payload: "Download-MaNiFeSt")
        let x86 = thinMachO(magic: 0xCFFAEDFE, payload: "download-manifest\0itms-services://")
        try fatMachO(first: arm64, second: x86).write(to: app.appendingPathComponent(fatPath))

        let report = try await audit(app).report(exit: 1, type: "app")
        report.expectOnly(failures: ["machOBytes"], advisory: "dsymSymbols")
        let findings = try #require(report.checks["machOBytes"]?.findings)
        #expect(findings.count == 4)
        #expect(findings.contains { $0.path == "Example.noexec" && $0.marker == "iosparkle" && $0.hitCount == 3 })
        #expect(findings.contains { $0.path == "Example.noexec" && $0.marker == "itms-services" && $0.hitCount == 1 })
        #expect(findings.contains { $0.path == fatPath && $0.marker == "download-manifest" && $0.hitCount == 2 })
        #expect(findings.contains { $0.path == fatPath && $0.marker == "itms-services" && $0.hitCount == 1 })
    }

    @Test(arguments: [UInt32(0xFEEDFACE), 0xCEFAEDFE, 0xCFFAEDFE, 0xBEBAFECA, 0xCAFEBABF, 0xBFBAFECA])
    func recognizesOtherMachOHeaderVariants(_ magic: UInt32) async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        let thin = thinMachO(magic: 0xCFFAEDFE, payload: "IOSPARKLE")
        let bytes: Data
        switch magic {
        case 0xFEEDFACE, 0xCEFAEDFE, 0xCFFAEDFE:
            bytes = thinMachO(magic: magic, payload: "IOSPARKLE")
        default:
            bytes = fatMachO(first: thin, second: thin, magic: magic)
        }
        try bytes.write(to: app.appendingPathComponent("swapped"))
        let report = try await audit(app).report(exit: 1, type: "app")
        report.expectOnly(failures: ["machOBytes"], advisory: "dsymSymbols")
    }

    @Test func ignoresJavaClassMagicAndExecutableNonMachOFiles() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        for major in [UInt16(45), 52, 65] {
            var java = Data([0xCA, 0xFE, 0xBA, 0xBE, 0, 0])
            appendInteger(major, to: &java)
            appendInteger(UInt16(7), to: &java) // Constant pool size.
            for (name, index) in [("Example", UInt16(1)), ("java/lang/Object", UInt16(3))] {
                java.append(1) // CONSTANT_Utf8
                appendInteger(UInt16(name.utf8.count), to: &java)
                java.append(contentsOf: name.utf8)
                java.append(7) // CONSTANT_Class
                appendInteger(index, to: &java)
            }
            // Include an unused marker and enough bytes to look like a full fat architecture table.
            java.append(contentsOf: [1, 0, 9])
            java.append(contentsOf: "iOSparkle".utf8)
            java.append(contentsOf: [1, 8, 0])
            java.append(Data(repeating: 0x41, count: 2048))
            java.append(contentsOf: [0, 0x21, 0, 2, 0, 4]) // Public class, this_class, super_class.
            java.append(Data(repeating: 0, count: 8)) // No interfaces, fields, methods, or attributes.
            try java.write(to: app.appendingPathComponent("Example\(major).class"))
        }
        let script = app.appendingPathComponent("example.sh")
        try Data("#!/bin/sh\necho 'itms-services'\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let report = try await audit(app).report(exit: 0, type: "app")
        report.expectOnly(advisory: "dsymSymbols")
    }

    @Test func scansAllCompanionDWARFFilesForRawAndDemangledSymbols() async throws {
        let work = try TestDirectory()
        let (archive, _) = try work.makeAuditArchive()
        let dsym = archive.appendingPathComponent("dSYMs/Example.dSYM")
        let raw = try makeDWARF(in: dsym, name: "Raw")
        let demangled = try makeDWARF(in: dsym, name: "Demangled")
        let secondBundle = try makeDWARF(in: archive.appendingPathComponent("dSYMs/Other.dSYM"))
        let reader = StubSymbols([
            raw.lastPathComponent: .init(raw: "_$s9iOSparkle16IOSparkleUpdaterV", demangled: "unrecognized Swift symbol"),
            demangled.lastPathComponent: .init(raw: "_undetected", demangled: "type metadata for Host.iOSparkle.IOSparkleUpdater"),
            secondBundle.lastPathComponent: .init(raw: "_alsoUndetected", demangled: "iOSparkle.IOSparkleUpdater.update() -> ()"),
        ])
        let report = try await audit(archive, symbols: reader).report(exit: 1, type: "xcarchive")
        report.expectOnly(failures: ["dsymSymbols"])
        let findings = try #require(report.checks["dsymSymbols"]?.findings)
        #expect(findings.count == 3)
        #expect(findings.contains { $0.path?.hasSuffix("/Raw") == true && $0.message.contains("_$s9iOSparkle") })
        #expect(findings.contains { $0.path?.hasSuffix("/Demangled") == true && $0.message.contains("Host.iOSparkle.") })
        #expect(findings.contains { $0.path?.contains("Other.dSYM") == true && $0.message.contains("iOSparkle.IOSparkleUpdater.update") })
    }

    @Test func scansDSYMsInsideIPAAndAlongsideBareArtifacts() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Payload/Host.app"))
        try makeDWARF(in: work.url.appendingPathComponent("Symbols/Inside.dSYM"), name: "Inside")
        let ipa = try zipIPA(in: work.url, entries: ["Payload", "Symbols"])
        try makeDWARF(in: work.url.appendingPathComponent("Example.dSYM"), name: "Archive")
        try makeDWARF(in: work.url.appendingPathComponent("Host.app.dSYM"), name: "Payload")
        try makeDWARF(in: app.deletingLastPathComponent().appendingPathComponent("dSYMs/Host.app.dSYM"), name: "Sibling")
        let reader = StubSymbols([
            "Inside": .init(raw: "9iOSparkleInside", demangled: "iOSparkle.Inside"),
            "Archive": .init(raw: "9iOSparkleArchive", demangled: "iOSparkle.Archive"),
            "Payload": .init(raw: "9iOSparklePayload", demangled: "iOSparkle.Payload"),
            "Sibling": .init(raw: "9iOSparkleSibling", demangled: "iOSparkle.Sibling"),
        ])

        let ipaReport = try await audit(ipa, symbols: reader).report(exit: 1, type: "ipa")
        ipaReport.expectOnly(failures: ["dsymSymbols"])
        let paths = ipaReport.checks["dsymSymbols"]?.findings.compactMap(\.path) ?? []
        #expect(Set(paths) == [
            "Symbols/Inside.dSYM/Contents/Resources/DWARF/Inside",
            "Example.dSYM/Contents/Resources/DWARF/Archive",
            "Host.app.dSYM/Contents/Resources/DWARF/Payload",
        ])

        let appReport = try await audit(app, symbols: reader).report(exit: 1, type: "app")
        appReport.expectOnly(failures: ["dsymSymbols"])
        #expect(appReport.checks["dsymSymbols"]?.findings.first?.path?.hasSuffix("/Sibling") == true)
    }

    @Test func bareArtifactsIgnoreDevelopmentTargetDSYMsAndScanMatchingCompanions() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("CleanApp.app"))
        try makeApp(at: work.url.appendingPathComponent("CleanAppDev.app"))
        try makeApp(at: work.url.appendingPathComponent("Payload/CleanApp.app"))
        let ipa = try zipIPA(in: work.url, entries: ["Payload"], name: "CleanApp.ipa")
        try makeDWARF(in: work.url.appendingPathComponent("CleanAppDev.app.dSYM"), name: "Dev")
        try makeDWARF(in: work.url.appendingPathComponent("dSYMs/CleanApp-Dev.app.dSYM"), name: "Dev")
        let reader = StubSymbols([
            "Dev": .init(raw: "9iOSparkleDev", demangled: "iOSparkle.Dev"),
            "Matching": .init(raw: "9iOSparkleMatching", demangled: "iOSparkle.Matching"),
        ])

        for (artifact, type) in [(app, "app"), (ipa, "ipa")] {
            let clean = try await audit(artifact, symbols: reader).report(exit: 0, type: type)
            clean.expectOnly(advisory: "dsymSymbols")
        }

        try makeDWARF(in: work.url.appendingPathComponent("CleanApp.app.dSYM"), name: "Matching")
        for (artifact, type) in [(app, "app"), (ipa, "ipa")] {
            let failed = try await audit(artifact, symbols: reader).report(exit: 1, type: type)
            failed.expectOnly(failures: ["dsymSymbols"])
            #expect(failed.checks["dsymSymbols"]?.findings.compactMap(\.path) == [
                "CleanApp.app.dSYM/Contents/Resources/DWARF/Matching",
            ])
        }
    }

    @Test func archiveRequiresReadableDWARF() async throws {
        let work = try TestDirectory()
        let (archive, _) = try work.makeAuditArchive()
        let noBundles = try await audit(archive).report(exit: 1, type: "xcarchive")
        noBundles.expectOnly(failures: ["dsymSymbols"])
        #expect(noBundles.checks["dsymSymbols"]?.findings.first?.message.contains("No dSYM bundles") == true)

        try makeDWARF(in: archive.appendingPathComponent("dSYMs/Corrupt.dSYM"))
        let invalidDWARF = try await audit(archive).report(exit: 1, type: "xcarchive")
        invalidDWARF.expectOnly(failures: ["dsymSymbols"])
        #expect(invalidDWARF.checks["dsymSymbols"]?.findings.first?.message.contains("Read DWARF symbols failed") == true)
    }

    @Test(arguments: ["Host", "iOSparkle"])
    func auditsRealSwiftDSYMWithXcrun(_ module: String) async throws {
        let work = try TestDirectory()
        let (archive, _) = try work.makeAuditArchive()
        let source = work.url.appendingPathComponent("Example.swift")
        let object = work.url.appendingPathComponent("Example.o")
        let library = work.url.appendingPathComponent("Example.dylib")
        let bundle = archive.appendingPathComponent("dSYMs/Example.dSYM")
        try Data("public struct Updater { public init() {} }\n".utf8).write(to: source)
        try runProcess("/usr/bin/xcrun", [
            "swiftc", "-emit-object", "-g", "-module-name", module, source.path, "-o", object.path,
        ], label: "Compile Swift dSYM fixture")
        try runProcess("/usr/bin/xcrun", [
            "swiftc", "-emit-library", object.path, "-o", library.path,
        ], label: "Link Swift dSYM fixture")
        try FileManager.default.createDirectory(at: bundle.deletingLastPathComponent(), withIntermediateDirectories: true)
        try runProcess("/usr/bin/xcrun", ["dsymutil", library.path, "-o", bundle.path], label: "Generate test dSYM")

        let leaks = module == "iOSparkle"
        let report = try await audit(archive).report(exit: leaks ? 1 : 0, type: "xcarchive")
        report.expectOnly(failures: leaks ? ["dsymSymbols"] : [])
        if leaks {
            let finding = try #require(report.checks["dsymSymbols"]?.findings.first)
            #expect(finding.path == "dSYMs/Example.dSYM/Contents/Resources/DWARF/Example.dylib")
            #expect(finding.message.contains("iOSparkle.Updater"))
        }
    }

    @Test func rejectsDevelopmentAdHocAndInHouseProfilesAcrossNestedExtensions() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        let profiles: [(String, [String: Any], String)] = [
            ("embedded.mobileprovision", ["ProvisionedDevices": ["device-id"]], "ProvisionedDevices is present"),
            ("PlugIns/Share.appex/embedded.mobileprovision", ["ProvisionedDevices": []], "ProvisionedDevices is present"),
            ("Watch/Companion.app/PlugIns/Watch.appex/embedded.mobileprovision",
             ["Entitlements": ["get-task-allow": true]], "get-task-allow is true"),
            ("Extensions/Widget.appex/embedded.mobileprovision", ["ProvisionsAllDevices": true], "ProvisionsAllDevices is true"),
        ]
        for (path, fields, _) in profiles {
            try writePlist(fields, to: app.appendingPathComponent(path))
        }
        let report = try await audit(app, decoder: PlistProfileDecoder()).report(exit: 1, type: "app")
        report.expectOnly(failures: ["provisioningProfile"], advisory: "dsymSymbols")
        let findings = try #require(report.checks["provisioningProfile"]?.findings)
        #expect(findings.count == profiles.count)
        for (path, _, reason) in profiles {
            #expect(findings.contains { $0.path == path && $0.message.contains(reason) && $0.message.contains("App Store Distribution") })
        }
        #expect(!findings.contains { $0.message.contains("device-id") })
    }

    @Test func distinguishesBooleansFromIntegersAndFailsOnUndecodableProfiles() async throws {
        let work = try TestDirectory()
        let app = try makeApp(at: work.url.appendingPathComponent("Example.app"))
        let profile = app.appendingPathComponent("embedded.mobileprovision")
        try writePlist(["Entitlements": ["get-task-allow": 1], "ProvisionsAllDevices": 1], to: profile)
        let numeric = try await audit(app, decoder: PlistProfileDecoder()).report(exit: 0, type: "app")
        numeric.expectOnly(advisory: "dsymSymbols")

        let invalidCMS = try await audit(app).report(exit: 1, type: "app")
        invalidCMS.expectOnly(failures: ["provisioningProfile"], advisory: "dsymSymbols")
        #expect(invalidCMS.checks["provisioningProfile"]?.findings.first?.message.contains("Could not decode") == true)
    }

    private func audit(
        _ artifact: URL,
        decoder: any ProvisioningProfileDecoding = CMSProfileDecoder(),
        symbols: any DSYMSymbolReading = XcrunDSYMSymbolReader()
    ) async -> CommandResult {
        await Command.execute(["audit-appstore", artifact.path, "--json"], profileDecoder: decoder, dsymSymbols: symbols)
    }
}

private struct AuditJSON: Decodable {
    struct Check: Decodable {
        struct Finding: Decodable {
            let path: String?
            let message: String
            let marker: String?
            let hitCount: Int?
        }

        let status: String
        let passed: Bool
        let findings: [Finding]
    }

    let artifactPath: String
    let artifactType: String
    let passed: Bool
    let checks: [String: Check]
    let advisories: [String]

    func expectOnly(failures: Set<String> = [], advisory: String? = nil) {
        let names = ["bundleTree", "infoPlist", "machOBytes", "dsymSymbols", "provisioningProfile"]
        #expect(Set(checks.keys) == Set(names))
        #expect(passed == failures.isEmpty)
        for name in names {
            let expected = failures.contains(name) ? "fail" : (name == advisory ? "advisory" : "pass")
            #expect(checks[name]?.status == expected, "\(name): \(checks[name]?.findings.map(\.message) ?? [])")
            #expect(checks[name]?.passed == (expected != "fail"))
            #expect(checks[name]?.findings.isEmpty == (expected == "pass"))
        }
    }
}

private extension CommandResult {
    func report(exit: Int32, type: String) throws -> AuditJSON {
        #expect(exitCode == exit, "stdout: \(stdout), stderr: \(stderr ?? "")")
        #expect(stderr == nil)
        let report = try JSONDecoder().decode(AuditJSON.self, from: Data(stdout.utf8))
        #expect(report.artifactType == type)
        return report
    }
}

private struct StubSymbols: DSYMSymbolReading {
    struct Output {
        let raw: String
        let demangled: String
    }

    let outputs: [String: Output]

    init(_ outputs: [String: Output]) {
        self.outputs = outputs
    }

    func mangledSymbols(in dwarf: URL) throws -> Data {
        let output = try #require(outputs[dwarf.lastPathComponent])
        return Data(output.raw.utf8)
    }

    func demangle(_ symbols: Data) throws -> Data {
        let raw = String(decoding: symbols, as: UTF8.self)
        let output = try #require(outputs.values.first { $0.raw == raw })
        return Data(output.demangled.utf8)
    }
}

private struct PlistProfileDecoder: ProvisioningProfileDecoding {
    func decode(_ profile: URL) throws -> [String: Any] {
        let fields = try PropertyListSerialization.propertyList(from: Data(contentsOf: profile), format: nil)
        return try #require(fields as? [String: Any])
    }
}

private extension TestDirectory {
    func makeAuditArchive() throws -> (archive: URL, app: URL) {
        let archive = url.appendingPathComponent("Example.xcarchive", isDirectory: true)
        let app = try makeApp(at: archive.appendingPathComponent("Products/Applications/Example.app", isDirectory: true))
        return (archive, app)
    }
}

@discardableResult
private func makeApp(at app: URL) throws -> URL {
    try writePlist(["CFBundleIdentifier": "com.example.app"], to: app.appendingPathComponent("Info.plist"))
    return app
}

private func writePlist(
    _ fields: [String: Any], to url: URL, format: PropertyListSerialization.PropertyListFormat = .binary
) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: fields, format: format, options: 0).write(to: url)
}

@discardableResult
private func makeDWARF(in bundle: URL, name: String = "Example") throws -> URL {
    let dir = bundle.appendingPathComponent("Contents/Resources/DWARF", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let dwarf = dir.appendingPathComponent(name)
    try Data("fake DWARF".utf8).write(to: dwarf)
    return dwarf
}

private func zipIPA(in directory: URL, entries: [String], name: String = "Example.ipa") throws -> URL {
    let ipa = directory.appendingPathComponent(name)
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.currentDirectoryURL = directory
    zip.arguments = ["-qry", ipa.path] + entries
    try zip.run()
    zip.waitUntilExit()
    try #require(zip.terminationStatus == 0)
    return ipa
}

private func thinMachO(magic: UInt32, payload: String = "") -> Data {
    var binary = Data()
    appendInteger(magic, to: &binary)
    binary.append(Data(repeating: 0, count: 28)) // No load commands or symbol table.
    binary.append(contentsOf: payload.utf8)
    return binary
}

private func fatMachO(first: Data, second: Data, magic: UInt32 = 0xCAFEBABE) -> Data {
    var binary = Data()
    let littleEndian = magic == 0xBEBAFECA || magic == 0xBFBAFECA
    let is64Bit = magic == 0xCAFEBABF || magic == 0xBFBAFECA
    appendInteger(magic, to: &binary)
    appendInteger(UInt32(2), to: &binary, littleEndian: littleEndian)
    let tableEnd = 8 + (is64Bit ? 64 : 40)
    let slices: [(UInt32, UInt32, Int, Data)] = [
        (0x0100000C, 0, tableEnd, first),
        (0x01000007, 3, tableEnd + first.count, second),
    ]
    for (cpu, subtype, offset, data) in slices {
        appendInteger(cpu, to: &binary, littleEndian: littleEndian)
        appendInteger(subtype, to: &binary, littleEndian: littleEndian)
        if is64Bit {
            appendInteger(UInt64(offset), to: &binary, littleEndian: littleEndian)
            appendInteger(UInt64(data.count), to: &binary, littleEndian: littleEndian)
        } else {
            appendInteger(UInt32(offset), to: &binary, littleEndian: littleEndian)
            appendInteger(UInt32(data.count), to: &binary, littleEndian: littleEndian)
        }
        appendInteger(UInt32(0), to: &binary, littleEndian: littleEndian) // Alignment exponent.
        if is64Bit { appendInteger(UInt32(0), to: &binary, littleEndian: littleEndian) }
    }
    binary.append(first)
    binary.append(second)
    return binary
}

private func appendInteger<T: FixedWidthInteger>(_ value: T, to bytes: inout Data, littleEndian: Bool = false) {
    let encoded = littleEndian ? value.littleEndian : value.bigEndian
    withUnsafeBytes(of: encoded) { bytes.append(contentsOf: $0) }
}
