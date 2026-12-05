import CoreFoundation
import CryptoKit
import Foundation

struct IPAFingerprint: Equatable {
    let sizeBytes: Int64
    let sha256: String

    static func read(_ url: URL) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hasher = Hasher()
        while let data = try file.read(upToCount: 256 * 1024), !data.isEmpty {
            hasher.update(data)
        }
        return hasher.finalize()
    }

    struct Hasher {
        private var hash = SHA256()
        private var sizeBytes: Int64 = 0

        mutating func update(_ data: Data) {
            sizeBytes += Int64(data.count)
            hash.update(data: data)
        }

        func finalize() -> IPAFingerprint {
            let hex = hash.finalize().map { String(format: "%02x", $0) }.joined()
            return IPAFingerprint(sizeBytes: sizeBytes, sha256: hex)
        }
    }
}

protocol ProvisioningProfileDecoding {
    func decode(_ profile: URL) throws -> [String: Any]
}

struct CMSProfileDecoder: ProvisioningProfileDecoding {
    func decode(_ profile: URL) throws -> [String: Any] {
        let data = try runProcess("/usr/bin/security", ["cms", "-D", "-i", profile.path], label: "Decode embedded.mobileprovision")
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CLIError("embedded.mobileprovision does not contain a provisioning profile dictionary.")
        }
        return plist
    }
}

struct IPA {
    let bundleId: String
    let version: String
    let build: Int
    let minimumOSVersion: String?
    let title: String

    var filename: String { "app-\(build).ipa" }

    init(archive: URL, unpackTo directory: URL, profileDecoder: any ProvisioningProfileDecoding) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try runProcess("/usr/bin/unzip", ["-qq", archive.path, "-d", directory.path], label: "Unpack IPA")
        let payload = directory.appendingPathComponent("Payload", isDirectory: true)
        guard try payload.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isRealDirectory else {
            throw CLIError("The IPA must contain a Payload directory.")
        }
        let apps = try FileManager.default.contentsOfDirectory(
            at: payload, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ).filter {
            try $0.pathExtension == "app" && $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isRealDirectory
        }
        guard apps.count == 1, let app = apps.first else {
            throw CLIError("The IPA must contain exactly one Payload/*.app directory.")
        }
        let info = app.appendingPathComponent("Info.plist")
        guard try info.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any]
        else { throw CLIError("The app must contain an Info.plist dictionary.") }
        bundleId = try Self.requiredString("CFBundleIdentifier", in: plist)
        version = try Self.requiredString("CFBundleShortVersionString", in: plist)
        let buildString = try Self.requiredString("CFBundleVersion", in: plist)
        guard buildString.wholeMatch(of: #/[0-9]+/#) != nil,
              let build = Int(buildString), build > 0 else {
            throw CLIError("CFBundleVersion must be a positive integer.")
        }
        self.build = build
        minimumOSVersion = try plist["MinimumOSVersion"].map { _ in try Self.requiredString("MinimumOSVersion", in: plist) }
        title = Self.nonEmptyString(plist["CFBundleDisplayName"]) ?? Self.nonEmptyString(plist["CFBundleName"]) ?? bundleId

        let embedded = app.appendingPathComponent("embedded.mobileprovision")
        guard (try? embedded.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw CLIError("OTA installation requires a signed iOS build with embedded.mobileprovision.")
        }
        let profile = try profileDecoder.decode(embedded)
        let devices = profile["ProvisionedDevices"] as? [String] ?? []
        let entitlements = profile["Entitlements"] as? [String: Any] ?? [:]
        guard !devices.isEmpty || isPlistTrue(profile["ProvisionsAllDevices"]) || isPlistTrue(entitlements["get-task-allow"]) else {
            throw CLIError("An App Store Distribution profile cannot be installed over itms-services://. Sign the IPA with Development or Ad Hoc provisioning.")
        }
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return string
    }

    private static func requiredString(_ key: String, in plist: [String: Any]) throws -> String {
        guard let value = nonEmptyString(plist[key]) else { throw CLIError("Info.plist requires a non-empty \(key).") }
        return value
    }
}

func isPlistTrue(_ value: Any?) -> Bool {
    guard let value = value as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
    return value.boolValue
}

private extension URLResourceValues {
    var isRealDirectory: Bool { isDirectory == true && isSymbolicLink == false }
}

@discardableResult
func runProcess(
    _ executable: String, _ arguments: [String], standardInput: FileHandle = .nullDevice, label: String
) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardInput = standardInput

    // Drain stdout as the subprocess runs. A file for stderr avoids blocking either pipe.
    let errorFile = FileManager.default.temporaryDirectory.appendingPathComponent("iosparkle-stderr-\(UUID())")
    defer { try? FileManager.default.removeItem(at: errorFile) }
    try Data().write(to: errorFile, options: .withoutOverwriting)
    let stderr = try FileHandle(forUpdating: errorFile)
    defer { try? stderr.close() }
    let stdout = Pipe()
    process.standardOutput = stdout
    process.standardError = stderr
    try process.run()
    let output = stdout.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        try stderr.seek(toOffset: 0)
        let detail = String(decoding: try stderr.readToEnd() ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        throw CLIError("\(label) failed (exit \(process.terminationStatus)).\(detail.isEmpty ? "" : " \(detail)")")
    }
    return output
}
