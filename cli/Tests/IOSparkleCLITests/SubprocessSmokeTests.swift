import Foundation
import Testing
@testable import IOSparkleCLICore

struct SubprocessSmokeTests {
    @Test func helpExitsZeroWithUsageOnStdoutAndEmptyStderr() throws {
        let result = try runCLI(["--help"])
        #expect(result.exitCode == 0)
        #expect(result.stdout.contains("Usage: iosparkle"))
        #expect(result.stdout.contains("publish"))
        #expect(result.stdout.contains("audit-appstore"))
        #expect(result.stderr.isEmpty)
    }

    @Test func invalidUsageExitsNonZeroWithoutStdoutNoise() throws {
        let topLevel = try runCLI(["--not-a-valid-option"])
        #expect(topLevel.exitCode == 64)
        #expect(topLevel.stdout.isEmpty)
        #expect(topLevel.stderr.contains("Unknown argument"))

        let subcommand = try runCLI(["publish", "--unknown-flag"])
        #expect(subcommand.exitCode == 64)
        #expect(subcommand.stdout.isEmpty)
        #expect(subcommand.stderr.contains("Unknown option"))
    }

    @Test func jsonErrorsKeepPureJSONOnStdoutAndDiagnosticsOnStderr() throws {
        let usageError = try runCLI(["publish", "--unknown-flag", "--json"])
        #expect(usageError.exitCode == 64)
        #expect(usageError.stderr.hasPrefix("iosparkle:"))
        #expect(!usageError.stderr.contains("\"status\""))
        let usageJSON = try #require(
            JSONSerialization.jsonObject(with: Data(usageError.stdout.utf8)) as? [String: Any]
        )
        #expect(usageJSON["status"] as? String == "error")
        #expect((usageJSON["error"] as? String)?.contains("Unknown option") == true)

        let work = try TestDirectory()
        let missingIPA = work.url.appendingPathComponent("missing.ipa")
        let out = work.url.appendingPathComponent("channel")
        let runtimeError = try runCLI([
            "publish",
            "--ipa", missingIPA.path,
            "--channel-url", "https://ota.example.com/smoke-dev",
            "--out", out.path,
            "--json",
        ])
        #expect(runtimeError.exitCode == 1)
        #expect(runtimeError.stderr.hasPrefix("iosparkle:"))
        #expect(!runtimeError.stderr.contains("\"status\""))
        let runtimeJSON = try #require(
            JSONSerialization.jsonObject(with: Data(runtimeError.stdout.utf8)) as? [String: Any]
        )
        #expect(runtimeJSON["status"] as? String == "error")
        #expect((runtimeJSON["error"] as? String)?.isEmpty == false)
    }

    @Test func publishOutEndToEndGeneratesFourFileChannelDirectory() throws {
        let work = try TestDirectory()
        let profile = try makeSignedProvisioningProfile(in: work)
        let ipa = try work.makeIPA(
            build: "42",
            info: ["CFBundleDisplayName": "Smoke App", "MinimumOSVersion": "17.0"],
            profile: profile
        )
        let out = work.url.appendingPathComponent("channel")
        let channelURL = "https://ota.example.com/smoke-dev"

        let result = try runCLI([
            "publish",
            "--ipa", ipa.path,
            "--channel-url", channelURL,
            "--out", out.path,
            "--notes", "Smoke release notes",
            "--commit", "1234567890abcdef",
            "--json",
        ])

        #expect(result.exitCode == 0, "stderr: \(result.stderr)")
        #expect(result.stderr.isEmpty)
        let json = try #require(
            JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any]
        )
        #expect(json["status"] as? String == "ok")
        #expect(json["build"] as? Int == 42)
        #expect(json["channelURL"] as? String == channelURL + "/")

        #expect(try filenames(out) == ["app-42.ipa", "feed.json", "index.html", "manifest.plist"])

        let feed = try readFeed(out)
        #expect(feed.bundleId == "com.example.app")
        #expect(feed.version == "1.2.3")
        #expect(feed.build == 42)
        #expect(feed.minimumOSVersion == "17.0")
        #expect(feed.releaseNotes == "Smoke release notes")
        #expect(feed.commit == "1234567890abcdef")

        let manifest = try Data(contentsOf: out.appendingPathComponent("manifest.plist"))
        #expect(try OTAManifest.ipaURL(from: manifest, matching: feed).absoluteString == channelURL + "/app-42.ipa")

        let html = try String(contentsOf: out.appendingPathComponent("index.html"), encoding: .utf8)
        #expect(html.contains("itms-services://?action=download-manifest"))
        #expect(html.contains("Smoke release notes"))
        #expect(try Data(contentsOf: out.appendingPathComponent("app-42.ipa")) == Data(contentsOf: ipa))
    }

    private struct ProcessOutput {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private func cliExecutableURL() throws -> URL {
        let bundleSibling = Bundle(for: TestDirectory.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("iosparkle")
        if FileManager.default.isExecutableFile(atPath: bundleSibling.path) {
            return bundleSibling
        }
        if let builtProducts = ProcessInfo.processInfo.environment["BUILT_PRODUCTS_DIR"] {
            let candidate = URL(fileURLWithPath: builtProducts, isDirectory: true).appendingPathComponent("iosparkle")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        throw CLIError("Could not locate compiled iosparkle executable next to test bundle at \(bundleSibling.path).")
    }

    private func runCLI(_ arguments: [String]) throws -> ProcessOutput {
        let scratch = try TestDirectory()
        let stdoutFile = scratch.url.appendingPathComponent("stdout.txt")
        let stderrFile = scratch.url.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: stdoutFile.path, contents: nil)
        FileManager.default.createFile(atPath: stderrFile.path, contents: nil)

        let stdoutHandle = try FileHandle(forWritingTo: stdoutFile)
        let stderrHandle = try FileHandle(forWritingTo: stderrFile)
        defer {
            try? stdoutHandle.close()
            try? stderrHandle.close()
        }

        let process = Process()
        process.executableURL = try cliExecutableURL()
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        try process.run()
        process.waitUntilExit()

        try stdoutHandle.close()
        try stderrHandle.close()

        let stdout = String(decoding: try Data(contentsOf: stdoutFile), as: UTF8.self)
        let stderr = String(decoding: try Data(contentsOf: stderrFile), as: UTF8.self)
        return ProcessOutput(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    private func makeSignedProvisioningProfile(in work: TestDirectory) throws -> Data {
        let dir = work.url.appendingPathComponent("cms-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = dir.appendingPathComponent("key.pem")
        let cert = dir.appendingPathComponent("cert.pem")
        let plist = dir.appendingPathComponent("profile.plist")
        let cms = dir.appendingPathComponent("embedded.mobileprovision")

        let profileXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>ProvisionedDevices</key>
            <array>
                <string>00008110-0000000000000001</string>
            </array>
        </dict>
        </plist>
        """
        try Data(profileXML.utf8).write(to: plist)

        _ = try runProcess(
            "/usr/bin/openssl",
            [
                "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                "-keyout", key.path,
                "-out", cert.path,
                "-days", "1",
                "-subj", "/CN=iOSparkleSmokeTest",
            ],
            label: "Generate test signing certificate"
        )
        _ = try runProcess(
            "/usr/bin/openssl",
            [
                "cms", "-sign", "-nodetach", "-binary",
                "-in", plist.path,
                "-signer", cert.path,
                "-inkey", key.path,
                "-out", cms.path,
                "-outform", "DER",
            ],
            label: "Sign synthetic embedded.mobileprovision"
        )
        return try Data(contentsOf: cms)
    }
}
