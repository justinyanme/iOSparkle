import Foundation

package enum Command {
    private static let usage = """
    Usage: iosparkle [--help | --version | <command>]

    Commands:
      next-build      Determine the next build number for a Channel
      publish         Publish a release to a Channel
      verify          Verify a published release
      audit-appstore  Run an App Store Audit on an archive, IPA, or app bundle
    """

    package static func run(arguments: [String]) async -> Int32 {
        let result = await execute(arguments)
        if !result.stdout.isEmpty { print(result.stdout) }
        if let error = result.stderr {
            FileHandle.standardError.write(Data((error + "\n").utf8))
        }
        return result.exitCode
    }

    static func execute(
        _ arguments: [String],
        session: URLSessionConfiguration = .ephemeral,
        profileDecoder: any ProvisioningProfileDecoding = CMSProfileDecoder(),
        remote: (any RemoteTransport)? = nil,
        dsymSymbols: any DSYMSymbolReading = XcrunDSYMSymbolReader()
    ) async -> CommandResult {
        switch arguments {
        case [], ["--help"]:
            return .success(usage)
        case ["--version"]:
            return .success("iosparkle 0.1.0-dev")
        default:
            break
        }

        guard let name = arguments.first, let command = Subcommand(rawValue: name) else {
            return .failure("Unknown argument '\(arguments[0])'.\n\(usage)", code: 64)
        }
        let flags = Array(arguments.dropFirst())
        if flags == ["--help"] { return .success(command.usage) }
        let options = Options(flags, command: command)
        let json = options.has("--json")
        do {
            if let error = options.error { throw error }
            switch command {
            case .nextBuild:
                let channel = try ChannelURL(options.required("--channel-url"), requireHTTPS: false)
                let http = try ChannelHTTP(options: options, configuration: session)
                let result = try await http.nextBuild(channel: channel)
                return try .success(json ? encodeJSON(result) : String(result.nextBuild))
            case .publish:
                let channel = try ChannelURL(options.required("--channel-url"), requireHTTPS: true)
                let publisher = try Publisher(
                    options: options, channel: channel, profileDecoder: profileDecoder, remote: remote
                )
                let result = try publisher.publish()
                return try .success(json ? encodeJSON(result) : "Published \(result.bundleId) \(result.version) (\(result.build)) to \(result.destination)")
            case .verify:
                let channel = try ChannelURL(options.required("--channel-url"), requireHTTPS: false)
                let http = try ChannelHTTP(options: options, configuration: session)
                let result = try await http.verify(channel: channel, localIPA: options["--ipa"])
                return try .success(json ? encodeJSON(result) : "Verified \(result.bundleId) \(result.version) (\(result.build)), \(result.sizeBytes) bytes, SHA-256 \(result.sha256)")
            case .auditAppStore:
                let audit = AppStoreAudit(profileDecoder: profileDecoder, symbolReader: dsymSymbols)
                let report = try audit.run(path: options.required("--path"))
                return try CommandResult(
                    stdout: json ? encodeJSON(report) : report.humanReadable,
                    stderr: nil,
                    exitCode: report.passed ? 0 : 1
                )
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            let code: Int32 = error is UsageError ? 64 : 1
            return .failure(message, code: code, json: json)
        }
    }
}

struct CommandResult {
    let stdout: String
    let stderr: String?
    let exitCode: Int32

    static func success(_ output: String) -> Self {
        Self(stdout: output, stderr: nil, exitCode: 0)
    }

    static func failure(_ message: String, code: Int32, json: Bool = false) -> Self {
        struct Failure: Encodable {
            let status = "error"
            let error: String
        }
        let output = json ? (try? encodeJSON(Failure(error: message))) ?? "" : ""
        return Self(stdout: output, stderr: "iosparkle: \(message)", exitCode: code)
    }
}

func encodeJSON(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

struct UsageError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct CLIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Subcommand: String {
    case nextBuild = "next-build"
    case publish
    case verify
    case auditAppStore = "audit-appstore"

    var usage: String {
        switch self {
        case .nextBuild:
            "Usage: iosparkle next-build --channel-url <url> [--header \"Key: Value\"]... [--timeout <seconds>] [--json]"
        case .publish:
            """
            Usage: iosparkle publish --ipa <path> --channel-url <url> (--out <dir> | --ssh <[user@]host:/remote/dir>)
                   [--ipa-url <url>] [--manifest-url <url>] [--commit <sha>] [--notes <text> | --notes-file <path>]
                   [--keep-builds <N>] [--ssh-port <port>] [--ssh-option <opt>]... [--force] [--json]
            """
        case .verify:
            "Usage: iosparkle verify --channel-url <url> [--ipa <local.ipa>] [--header \"Key: Value\"]... [--timeout <seconds>] [--json]"
        case .auditAppStore:
            """
            Usage: iosparkle audit-appstore <archive-or-ipa-path> [--json]
                   iosparkle audit-appstore --path <path> [--json]

            Accepts an .xcarchive, .ipa, or .app. Use -- before a positional path starting with '-'.
            """
        }
    }

    var valueOptions: Set<String> {
        switch self {
        case .nextBuild:
            ["--channel-url", "--header", "--timeout"]
        case .verify:
            ["--channel-url", "--header", "--timeout", "--ipa"]
        case .publish:
            ["--channel-url", "--ipa", "--out", "--ssh", "--ipa-url", "--manifest-url", "--commit",
             "--notes", "--notes-file", "--keep-builds", "--ssh-port", "--ssh-option"]
        case .auditAppStore:
            ["--path"]
        }
    }
}

struct Options {
    private var values: [String: [String]] = [:]
    private(set) var error: UsageError?

    init(_ arguments: [String], command: Subcommand) {
        let switches: Set = command == .publish ? ["--json", "--force"] : ["--json"]
        let valueOptions = command.valueOptions
        let repeatable: Set = ["--header", "--ssh-option"]
        var positionalOnly = false
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            if command == .auditAppStore && !positionalOnly && argument == "--" {
                positionalOnly = true
                continue
            }
            let isPath = command == .auditAppStore && (positionalOnly || !argument.hasPrefix("-"))
            let parts = argument.utf8.split(separator: 0x3D, maxSplits: 1, omittingEmptySubsequences: false)
            let option = isPath ? "--path" : String(decoding: parts.first ?? argument.utf8[...], as: UTF8.self)
            let attached = isPath ? argument : parts.dropFirst().first.map { String(decoding: $0, as: UTF8.self) }
            let optionValues: [String]
            if valueOptions.contains(option) {
                if option == "--path", attached == nil, remaining.first?.hasPrefix("-") == true {
                    error = error ?? UsageError("Missing value for --path.")
                    continue
                }
                guard let value = attached ?? remaining.popFirst() else {
                    error = error ?? UsageError("Missing value for \(option).")
                    continue
                }
                optionValues = [value]
            } else if switches.contains(option) {
                guard attached == nil else {
                    error = error ?? UsageError("\(option) does not take a value.")
                    continue
                }
                optionValues = []
            } else {
                error = error ?? UsageError("Unknown option '\(option)'.\n\(command.usage)")
                continue
            }
            // Keep parsing after an error so real --json switches still format usage errors.
            guard values[option] == nil || repeatable.contains(option) else {
                error = error ?? UsageError("\(option) may only be passed once.")
                continue
            }
            values[option, default: []].append(contentsOf: optionValues)
        }
    }

    subscript(_ name: String) -> String? { values[name]?.first }
    func all(_ name: String) -> [String] { values[name] ?? [] }
    func has(_ name: String) -> Bool { values[name] != nil }

    func required(_ name: String) throws -> String {
        guard let value = self[name], !value.isEmpty else {
            throw UsageError("\(name) is required and must be non-empty.")
        }
        return value
    }
}

struct ChannelURL {
    let url: URL

    init(_ value: String, requireHTTPS: Bool) throws {
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || (!requireHTTPS && scheme == "http"),
              components.host?.isEmpty == false, components.user == nil, components.password == nil
        else {
            throw UsageError("--channel-url must be an absolute \(requireHTTPS ? "HTTPS" : "HTTP or HTTPS") URL.")
        }
        if !components.percentEncodedPath.hasSuffix("/") { components.percentEncodedPath += "/" }
        guard let url = components.url else { throw UsageError("Invalid --channel-url.") }
        self.url = url
    }

    func file(_ name: String) -> URL {
        url.appendingPathComponent(name).removingQueryAndFragment
    }
}

private extension URL {
    var removingQueryAndFragment: URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else { return self }
        components.percentEncodedQuery = nil
        components.percentEncodedFragment = nil
        return components.url ?? self
    }
}

func httpsURL(_ value: String) -> URL? {
    guard let url = URL(string: value), url.scheme?.lowercased() == "https",
          url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
    return url
}
