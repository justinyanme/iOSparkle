import CoreGraphics
import Foundation
import Testing
import Vision
@testable import IOSparkleCLICore

struct PublisherTests {
    @Test func publishesBinaryPlistIPAAndSelfContainedFirstInstallPage() async throws {
        let work = try TestDirectory()
        let title = #"Paper & <Graphite> "Expo" 'Edition'"#
        let notes = "Changes\n<script>bad & worse</script>"
        let ipa = try work.makeIPA(build: "118", info: ["CFBundleDisplayName": title, "MinimumOSVersion": "17.2"])
        let notesFile = work.url.appendingPathComponent("notes.txt")
        try notes.write(to: notesFile, atomically: true, encoding: .utf8)
        let out = work.url.appendingPathComponent("new/channel")
        let manifestURL = "https://ota.example.com/install?token=x%2Fy&mode=one+two"
        let ipaURL = "https://example.com/signed/ios?X-Amz-Credential=a%2Fb&X-Amz-Signature=example"
        let result = await publish(ipa, to: out, extra: [
            "--notes-file", notesFile.path, "--commit", "1234567890abcdef",
            "--manifest-url", manifestURL, "--ipa-url", ipaURL,
        ])
        let json = try result.requireSuccessJSON()
        #expect(json["build"] as? Int == 118)
        #expect(json["channelURL"] as? String == channel + "/")

        #expect(try filenames(out) == ["app-118.ipa", "feed.json", "index.html", "manifest.plist"])
        let feed = try readFeed(out)
        let expected = try IPAFingerprint.read(ipa)
        #expect(feed.build == 118)
        #expect(feed.bundleId == "com.example.app")
        #expect(feed.version == "1.2.3")
        #expect(feed.minimumOSVersion == "17.2")
        #expect(feed.sizeBytes == expected.sizeBytes)
        #expect(feed.sha256 == expected.sha256)
        #expect(feed.manifestURL?.absoluteString == manifestURL)
        #expect(feed.releaseNotes == notes)
        #expect(feed.commit == "1234567890abcdef")
        #expect(abs(try #require(feed.publishedAt).timeIntervalSinceNow) < 30)
        #expect(try Data(contentsOf: out.appendingPathComponent("app-118.ipa")) == Data(contentsOf: ipa))

        let manifest = try String(contentsOf: out.appendingPathComponent("manifest.plist"), encoding: .utf8)
        #expect(manifest.contains("Paper &amp; &lt;Graphite&gt; &quot;Expo&quot; &apos;Edition&apos;"))
        #expect(!manifest.lowercased().contains("md5"))
        #expect(!manifest.lowercased().contains("sha256"))
        let plist = try #require(PropertyListSerialization.propertyList(from: Data(manifest.utf8), format: nil) as? [String: Any])
        let items = try #require(plist["items"] as? [[String: Any]])
        let metadata = try #require(items.first?["metadata"] as? [String: String])
        #expect(metadata == [
            "bundle-identifier": "com.example.app", "bundle-version": "1.2.3",
            "platform-identifier": "com.apple.platform.iphoneos", "kind": "software", "title": title,
        ])
        #expect(try OTAManifest.ipaURL(from: Data(manifest.utf8), matching: feed).absoluteString == ipaURL)

        let page = try String(contentsOf: out.appendingPathComponent("index.html"), encoding: .utf8)
        #expect(page.contains(#"href="itms-services://?action=download-manifest&amp;url=https%3A%2F%2Fota.example.com%2Finstall%3Ftoken%3Dx%252Fy%26mode%3Done%2Btwo""#))
        #expect(page.contains("&lt;script&gt;bad &amp; worse&lt;/script&gt;"))
        #expect(!page.contains("<script>bad"))
        #expect(page.contains("document.querySelectorAll('time[datetime]')"))
        #expect(page.contains("12345678"))
        #expect(!page.contains("1234567890abcdef"))
        #expect(page.contains("prefers-color-scheme: dark"))
        #expect(page.contains("<svg"))
        #expect(try decodeSVGQR(page) == channel + "/")
        #expect(try filenames(work.url.appendingPathComponent("new")) == ["channel"])
    }

    @Test func retainsTheNewestBuildsNumericallyAndAlwaysKeepsTheNewIPA() async throws {
        let work = try TestDirectory()
        let out = work.url.appendingPathComponent("channel")
        for build in ["2", "9", "10"] {
            let ipa = try work.makeIPA(build: build)
            _ = try await publish(ipa, to: out, extra: ["--keep-builds", "2"]).requireSuccessJSON()
        }
        let feed = try readFeed(out)
        #expect(feed.build == 10)
        #expect(feed.manifestURL == nil)
        #expect(feed.minimumOSVersion == nil)
        #expect(try filenames(out) == ["app-10.ipa", "app-9.ipa", "feed.json", "index.html", "manifest.plist"])
        let manifest = try Data(contentsOf: out.appendingPathComponent("manifest.plist"))
        #expect(try OTAManifest.ipaURL(from: manifest, matching: feed).absoluteString == channel + "/app-10.ipa")

        let unrelated = out.appendingPathComponent(".well-known/info.txt")
        try FileManager.default.createDirectory(at: unrelated.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data("retained".utf8).write(to: unrelated)
        let old = try work.makeIPA(build: "1", format: .xml)
        _ = try await publish(old, to: out, extra: ["--force"]).requireSuccessJSON()
        #expect(try filenames(out) == [".well-known", "app-1.ipa", "app-10.ipa", "feed.json", "index.html", "manifest.plist"])
        #expect(try Data(contentsOf: unrelated) == Data("retained".utf8))
        #expect(try readFeed(out).build == 1)
    }

    @Test func publishesAWorldReadableCopyOfAnOwnerOnlyIPA() async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: "1")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ipa.path)
        let out = work.url.appendingPathComponent("channel")

        _ = try await publish(ipa, to: out).requireSuccessJSON()

        #expect(try permissions(of: out.appendingPathComponent("app-1.ipa")) == 0o644)
        #expect(try permissions(of: ipa) == 0o600)
    }

    @Test(arguments: ["-- Fix", "---", "--json"])
    func notesConsumeTheNextArgumentAsLiteralText(notes: String) async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: "1")
        let out = work.url.appendingPathComponent("channel")
        let result = await Command.execute([
            "publish", "--ipa", ipa.path, "--channel-url", channel, "--out", out.path, "--notes", notes,
        ], profileDecoder: TestProfile())

        #expect(result.exitCode == 0)
        #expect(result.stderr == nil)
        #expect(result.stdout.hasPrefix("Published "))
        #expect(try readFeed(out).releaseNotes == notes)
    }

    @Test(arguments: ["--json", "\u{0301}Fix=a=b", ""])
    func supportsEqualsForValueOptionsAlongsideJSONSwitch(notes: String) async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: "1")
        let out = work.url.appendingPathComponent("channel")
        let result = await Command.execute([
            "publish", "--ipa=\(ipa.path)", "--channel-url=\(channel)", "--out=\(out.path)",
            "--notes=\(notes)", "--keep-builds=1", "--json",
        ], profileDecoder: TestProfile())

        _ = try result.requireSuccessJSON()
        #expect(try readFeed(out).releaseNotes == notes)
    }

    @Test func onlyParsedJSONSwitchesAffectUsageErrors() async throws {
        let notes = await Command.execute(["publish", "--notes", "--json", "--unknown"])
        #expect(notes.exitCode == 64)
        #expect(notes.stdout.isEmpty)
        #expect(notes.stderr?.contains("Unknown option") == true)

        let flag = await Command.execute(["publish", "--unknown", "--json"])
        try flag.expectFailure("Unknown option")

        let attached = await Command.execute(["publish", "--force=true", "--json"])
        try attached.expectFailure("--force does not take a value")
    }

    @Test func rejectsDuplicateStaleAndDifferentBundleBuildsUntilForced() async throws {
        let work = try TestDirectory()
        let out = work.url.appendingPathComponent("channel")
        let first = try work.makeIPA(build: "4")
        let old = try work.makeIPA(build: "3")
        let other = try work.makeIPA(build: "5", info: ["CFBundleIdentifier": "com.example.other"])
        _ = try await publish(first, to: out).requireSuccessJSON()
        try await publish(first, to: out).expectFailure("must be greater")
        try await publish(old, to: out).expectFailure("must be greater")
        try await publish(other, to: out).expectFailure("differs from IPA bundleId")
        #expect(try readFeed(out).build == 4)

        _ = try await publish(other, to: out, extra: ["--force"]).requireSuccessJSON()
        #expect(try readFeed(out).bundleId == "com.example.other")
    }

    @Test func malformedExistingFeedRequiresForceAndActiveLockPreventsPublication() async throws {
        let work = try TestDirectory()
        let out = work.url.appendingPathComponent("channel")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
        try Data("invalid".utf8).write(to: out.appendingPathComponent("feed.json"))
        let ipa = try work.makeIPA(build: "1")
        try await publish(ipa, to: out).expectFailure("Existing feed.json is invalid")
        let lock = work.url.appendingPathComponent(".iosparkle-lock-channel")
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        try await publish(ipa, to: out, extra: ["--force"]).expectFailure("Could not lock Channel directory")
        #expect(FileManager.default.fileExists(atPath: lock.path))
        try FileManager.default.removeItem(at: lock)
        _ = try await publish(ipa, to: out, extra: ["--force"]).requireSuccessJSON()
        #expect(try readFeed(out).build == 1)
    }

    @Test func rejectsUnsignedAndAppStoreDistributionIPAs() async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: "1", profile: nil)
        let out = work.url.appendingPathComponent("channel")
        try await publish(ipa, to: out).expectFailure("requires a signed iOS build with embedded.mobileprovision")

        let signedIPA = try work.makeIPA(build: "1")
        for fields: [String: Any] in [
            [:], ["ProvisionedDevices": []], ["ProvisionsAllDevices": false],
            ["ProvisionsAllDevices": 1], ["Entitlements": ["get-task-allow": false]],
        ] {
            let result = await publish(signedIPA, to: out, decoder: TestProfile(fields: fields))
            try result.expectFailure("An App Store Distribution profile cannot be installed over itms-services://")
            #expect(result.stderr?.contains("Development or Ad Hoc") == true)
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    @Test(arguments: ["0", "-2", "1.2", "1e2", " 3", ""])
    func rejectsInvalidBuildNumber(build: String) async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: build)
        try await publish(ipa, to: work.url.appendingPathComponent("channel")).expectFailure("CFBundleVersion")
    }

    @Test func acceptsEnterpriseAndGetTaskAllowProfiles() async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: "1")
        _ = try await publish(ipa, to: work.url.appendingPathComponent("enterprise"),
                              decoder: TestProfile(fields: ["ProvisionsAllDevices": true])).requireSuccessJSON()
        _ = try await publish(ipa, to: work.url.appendingPathComponent("development"),
                              decoder: TestProfile(fields: ["Entitlements": ["get-task-allow": true]])).requireSuccessJSON()
    }

    @Test func decodesAnActualCMSProfileWithoutAnInjectedDecoder() async throws {
        let work = try TestDirectory()
        let cert = work.url.appendingPathComponent("cert.pem")
        let key = work.url.appendingPathComponent("key.pem")
        let plist = work.url.appendingPathComponent("profile.plist")
        let cms = work.url.appendingPathComponent("profile.cms")
        try PropertyListSerialization.data(fromPropertyList: ["ProvisionedDevices": ["example"]], format: .xml, options: 0).write(to: plist)
        try runProcess("/usr/bin/openssl", [
            "req", "-new", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Example Test",
            "-days", "1", "-keyout", key.path, "-out", cert.path,
        ], label: "Generate test CMS identity")
        try runProcess("/usr/bin/openssl", [
            "smime", "-sign", "-binary", "-nodetach", "-outform", "DER", "-signer", cert.path,
            "-inkey", key.path, "-in", plist.path, "-out", cms.path,
        ], label: "Sign test provisioning plist")
        let ipa = try work.makeIPA(build: "1", profile: Data(contentsOf: cms))
        let out = work.url.appendingPathComponent("channel")
        _ = try await publish(ipa, to: out, decoder: CMSProfileDecoder()).requireSuccessJSON()
    }

    @Test func rejectsUndecodableCMS() async throws {
        let work = try TestDirectory()
        let ipa = try work.makeIPA(build: "1")
        try await publish(ipa, to: work.url.appendingPathComponent("channel"), decoder: CMSProfileDecoder())
            .expectFailure("Decode embedded.mobileprovision failed")
    }

    private func publish(
        _ ipa: URL, to out: URL, extra: [String] = [],
        decoder: any ProvisioningProfileDecoding = TestProfile()
    ) async -> CommandResult {
        await Command.execute(
            ["publish", "--ipa", ipa.path, "--channel-url", channel, "--out", out.path, "--json"] + extra,
            profileDecoder: decoder
        )
    }
}

let channel = "https://ota.example.com/development"

struct TestProfile: ProvisioningProfileDecoding {
    var fields: [String: Any] = ["ProvisionedDevices": ["example"]]

    func decode(_ profile: URL) throws -> [String: Any] {
        #expect(try Data(contentsOf: profile) == Data("synthetic profile".utf8))
        return fields
    }
}

extension TestDirectory {
    func makeIPA(
        build: String, info: [String: Any] = [:], format: PropertyListSerialization.PropertyListFormat = .binary,
        profile: Data? = Data("synthetic profile".utf8)
    ) throws -> URL {
        let root = url.appendingPathComponent("fixture-\(UUID())")
        let app = root.appendingPathComponent("Payload/Example.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let defaults: [String: Any] = [
            "CFBundleIdentifier": "com.example.app", "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": build, "CFBundleName": "Example",
        ]
        let plist = try PropertyListSerialization.data(
            fromPropertyList: defaults.merging(info) { _, value in value }, format: format, options: 0
        )
        try plist.write(to: app.appendingPathComponent("Info.plist"))
        if let profile { try profile.write(to: app.appendingPathComponent("embedded.mobileprovision")) }
        let ipa = root.appendingPathComponent("example.ipa")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-qr", ipa.path, "Payload"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        return ipa
    }
}

func filenames(_ url: URL) throws -> Set<String> {
    Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
}

func readFeed(_ directory: URL) throws -> FeedV1 {
    try FeedV1.decode(from: Data(contentsOf: directory.appendingPathComponent("feed.json")))
}

private func decodeSVGQR(_ html: String) throws -> String? {
    let bounds = try #require(html.firstMatch(of: #/viewBox="-4 -4 ([0-9]+) ([0-9]+)"/#))
    let width = try #require(Int(bounds.output.1))
    let height = try #require(Int(bounds.output.2))
    let scale = 5
    let rowBytes = width * scale
    let rows = height * scale
    var gray = Data(repeating: 255, count: rowBytes * rows)
    for match in html.matches(of: #/M([0-9]+) ([0-9]+)h1v1h-1z/#) {
        let x = (try #require(Int(match.output.1)) + 4) * scale
        let y = (try #require(Int(match.output.2)) + 4) * scale
        for dy in 0..<scale {
            for dx in 0..<scale {
                gray[(y + dy) * rowBytes + x + dx] = 0
            }
        }
    }
    let provider = try #require(CGDataProvider(data: gray as CFData))
    let image = try #require(CGImage(
        width: rowBytes, height: rows, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: rowBytes,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ))
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    try VNImageRequestHandler(cgImage: image).perform([request])
    return request.results?.first?.payloadStringValue
}
