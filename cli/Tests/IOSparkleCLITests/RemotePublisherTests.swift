import Foundation
import Testing
@testable import IOSparkleCLICore

struct RemotePublisherTests {
    @Test func stagesAndAtomicallySwitchesSSHReleasesOnTheSameFilesystem() async throws {
        let work = try TestDirectory()
        let target = work.url.appendingPathComponent("hosted/Channel's files")
        let transport = ShellLoopback()
        let first = try work.makeIPA(build: "3")
        _ = try await publish(first, to: target, via: transport).requireSuccessJSON()
        let firstTarget = try FileManager.default.destinationOfSymbolicLink(atPath: target.path)
        #expect(firstTarget.hasPrefix(".iosparkle-release-Channel's files-"))
        let firstIPA = target.appendingPathComponent("app-3.ipa")
        let firstInode = try inode(firstIPA)

        let second = try work.makeIPA(build: "12")
        _ = try await publish(second, to: target, via: transport).requireSuccessJSON()
        let secondTarget = try FileManager.default.destinationOfSymbolicLink(atPath: target.path)
        #expect(secondTarget != firstTarget)
        #expect(try filenames(target) == ["app-3.ipa", "app-12.ipa", "feed.json", "index.html", "manifest.plist"])
        #expect(try inode(firstIPA) == firstInode)

        let third = try work.makeIPA(build: "13")
        _ = try await publish(third, to: target, via: transport).requireSuccessJSON()
        let thirdTarget = try FileManager.default.destinationOfSymbolicLink(atPath: target.path)
        #expect(try readFeed(target).build == 13)
        #expect(try filenames(target) == ["app-12.ipa", "app-13.ipa", "feed.json", "index.html", "manifest.plist"])
        #expect(try filenames(target.deletingLastPathComponent()) == [target.lastPathComponent, thirdTarget])

        #expect(transport.uploadedFiles == [
            ["app-3.ipa", "manifest.plist", "index.html", "feed.json"],
            ["app-12.ipa", "manifest.plist", "index.html", "feed.json"],
            ["app-13.ipa", "manifest.plist", "index.html", "feed.json"],
        ])
        #expect(transport.uploadDirectories.allSatisfy {
            URL(fileURLWithPath: $0).lastPathComponent.hasPrefix(".iosparkle-stage-")
                && URL(fileURLWithPath: $0).deletingLastPathComponent().path == target.deletingLastPathComponent().path
        })
        let script = try #require(transport.scripts.last { $0.contains("ln -s") })
        #expect(script.contains(#"ln "$target"/'app-12.ipa' "$stage"/'app-12.ipa' || cp -p "$target"/'app-12.ipa' "$stage"/'app-12.ipa'"#))
        #expect(script.contains(#"mv -f "$stage" "$release""#))
        #expect(script.contains(#"mv -f "$switch_dir/$name" "$parent""#))
        #expect(!script.contains("python"))
        #expect(!script.contains("plutil"))
    }

    @Test func sshCopiesRetainedIPAWhenHardLinkIsDenied() async throws {
        let work = try TestDirectory()
        let target = work.url.appendingPathComponent("channel")
        let transport = ShellLoopback()
        let first = try work.makeIPA(build: "1")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: first.path)
        _ = try await publish(first, to: target, via: transport).requireSuccessJSON()
        let retained = target.appendingPathComponent("app-1.ipa")
        let originalInode = try inode(retained)
        #expect(try permissions(of: retained) == 0o644)

        transport.denyHardLinks = true
        let second = try work.makeIPA(build: "2")
        _ = try await publish(second, to: target, via: transport).requireSuccessJSON()

        let copiedInode = try inode(retained)
        #expect(copiedInode != originalInode)
        #expect(try Data(contentsOf: retained) == Data(contentsOf: first))
        #expect(try permissions(of: retained) == 0o644)
        #expect(try readFeed(target).build == 2)
    }

    @Test func sshChecksExistingFeedAndMigratesAPlainDirectoryWithRollback() async throws {
        let work = try TestDirectory()
        let first = try work.makeIPA(build: "8")
        let target = work.url.appendingPathComponent("channel")
        let local = await Command.execute(
            ["publish", "--ipa", first.path, "--channel-url", channel, "--out", target.path, "--json"],
            profileDecoder: TestProfile()
        )
        _ = try local.requireSuccessJSON()
        try Data("custom".utf8).write(to: target.appendingPathComponent(".custom"))
        let transport = ShellLoopback()
        try await publish(first, to: target, via: transport).expectFailure("must be greater")
        #expect(transport.uploadedFiles.isEmpty)

        let other = try work.makeIPA(build: "9", info: ["CFBundleIdentifier": "com.example.other"])
        try await publish(other, to: target, via: transport).expectFailure("differs from IPA bundleId")
        #expect(transport.uploadedFiles.isEmpty)

        let replacement = try work.makeIPA(build: "9")
        transport.failSwitch = true
        try await publish(replacement, to: target, via: transport).expectFailure("simulated final mv failure")
        #expect(try readFeed(target).build == 8)
        #expect(try !filenames(work.url).contains { $0.hasPrefix(".iosparkle-") })

        transport.failSwitch = false
        _ = try await publish(other, to: target, via: transport, extra: ["--force"]).requireSuccessJSON()
        #expect(try readFeed(target).bundleId == "com.example.other")
        #expect(try Data(contentsOf: target.appendingPathComponent(".custom")) == Data("custom".utf8))
    }

    @Test func failedUploadCleansStageAndLeavesTheCurrentChannelAvailableForRetry() async throws {
        let work = try TestDirectory()
        let target = work.url.appendingPathComponent("channel")
        let transport = ShellLoopback()
        let first = try work.makeIPA(build: "1")
        _ = try await publish(first, to: target, via: transport).requireSuccessJSON()
        let before = try filenames(work.url)
        let second = try work.makeIPA(build: "2")

        transport.failUpload = true
        try await publish(second, to: target, via: transport).expectFailure("simulated partial upload")
        #expect(try readFeed(target).build == 1)
        #expect(try filenames(work.url).subtracting(before).allSatisfy { $0.hasPrefix("fixture-") })

        transport.failUpload = false
        _ = try await publish(second, to: target, via: transport, extra: ["--keep-builds", "1"]).requireSuccessJSON()
        #expect(try readFeed(target).build == 2)
        #expect(try filenames(target) == ["app-2.ipa", "feed.json", "index.html", "manifest.plist"])
    }

    @Test func validatesSSHOptionsAndDestination() throws {
        let target = try SSHDestination("deploy@ota.example.com:/remote/Channel files/", port: "2222")
        #expect(target.host == "deploy@ota.example.com")
        #expect(target.path == "/remote/Channel files")
        #expect(target.parent == "/remote/")
        #expect(target.port == 2222)
        #expect(throws: UsageError.self) { try SSHDestination("ota.example.com:/", port: nil) }
        #expect(throws: UsageError.self) { try SSHDestination("ota.example.com:/remote/../channel", port: nil) }
        #expect(throws: UsageError.self) { try SSHDestination("-invalid:/remote/channel", port: nil) }
        #expect(throws: UsageError.self) { try SSHDestination("ota.example.com:/remote/channel", port: "65536") }
    }

    @Test func splitsPOSIXSlashesEvenBeforeCombiningMarks() throws {
        #expect(throws: UsageError.self) {
            try SSHDestination("ota.example.com:/remote/../\u{0301}channel", port: nil)
        }
        #expect(throws: UsageError.self) {
            try SSHDestination("ota.example.com:/remote/./\u{0301}channel", port: nil)
        }
        let target = try SSHDestination("ota.example.com:/\u{0301}remote//\u{0301}channel/", port: nil)
        #expect(target.parent == "/\u{0301}remote/")
        #expect(target.name == "\u{0301}channel")
        #expect(target.path == "/\u{0301}remote/\u{0301}channel")

        let direct = try SSHDestination("ota.example.com:/\u{0301}channel", port: nil)
        #expect(direct.parent == "/")
        #expect(direct.name == "\u{0301}channel")
    }

    private func publish(
        _ ipa: URL, to target: URL, via transport: ShellLoopback, extra: [String] = []
    ) async -> CommandResult {
        await Command.execute([
            "publish", "--ipa", ipa.path, "--channel-url", channel, "--ssh",
            "deploy@ota.example.com:\(target.path)", "--ssh-port", "2222", "--ssh-option", "ConnectTimeout=3", "--json",
        ] + extra, profileDecoder: TestProfile(), remote: transport)
    }

    private func inode(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require(attributes[.systemFileNumber] as? UInt64)
    }
}

private final class ShellLoopback: RemoteTransport {
    private(set) var scripts: [String] = []
    private(set) var uploadedFiles: [[String]] = []
    private(set) var uploadDirectories: [String] = []
    var failUpload = false
    var failSwitch = false
    var denyHardLinks = false

    func shell(_ script: String) throws -> Data {
        scripts.append(script)
        let failure = """
        mv() {
            case "$2" in
                */.iosparkle-switch-*/*)
                    case "$3" in
                        */previous) ;;
                        */) printf '%s\n' 'simulated final mv failure' >&2; return 1 ;;
                    esac
                    ;;
            esac
            command mv "$@"
        }

        """
        let hardLinkDenial = """
        ln() {
            if [ "$1" = '-s' ]; then command ln "$@"; return; fi
            printf '%s\n' 'simulated hard-link denial' >&2
            return 1
        }

        """
        let preamble = (failSwitch ? failure : "") + (denyHardLinks ? hardLinkDenial : "")
        return try runProcess("/bin/sh", ["-c", preamble + script], label: "Loopback SSH")
    }

    func upload(_ files: [URL], to directory: String) throws {
        uploadedFiles.append(files.map(\.lastPathComponent))
        uploadDirectories.append(directory)
        let stage = URL(fileURLWithPath: directory, isDirectory: true)
        for file in files {
            try FileManager.default.copyItem(at: file, to: stage.appendingPathComponent(file.lastPathComponent))
            if failUpload { throw CLIError("simulated partial upload") }
        }
    }
}
