import Foundation

struct PublishResult: Encodable {
    let status = "ok"
    let channelURL: URL
    let destination: String
    let bundleId: String
    let version: String
    let build: Int
    let sizeBytes: Int64
    let sha256: String
}

struct Publisher {
    private enum Destination {
        case local(URL)
        case ssh(SSHDestination, any RemoteTransport)

        var description: String {
            switch self {
            case .local(let directory): directory.path
            case .ssh(let destination, _): destination.description
            }
        }
    }

    private let archive: URL
    private let channel: ChannelURL
    private let destination: Destination
    private let profileDecoder: any ProvisioningProfileDecoding
    private let ipaURL: URL?
    private let manifestURL: URL?
    private let commit: String?
    private let notes: String?
    private let keepBuilds: Int
    private let force: Bool

    init(options: Options, channel: ChannelURL, profileDecoder: any ProvisioningProfileDecoding, remote: (any RemoteTransport)?) throws {
        archive = URL(fileURLWithPath: try options.required("--ipa"))
        self.channel = channel
        self.profileDecoder = profileDecoder
        switch (options["--out"], options["--ssh"]) {
        case let (path?, nil) where !path.isEmpty:
            guard !options.has("--ssh-port"), !options.has("--ssh-option") else {
                throw UsageError("--ssh-port and --ssh-option require --ssh.")
            }
            let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            guard directory.path != "/" else { throw UsageError("--out must name a Channel directory.") }
            destination = .local(directory)
        case let (nil, target?) where !target.isEmpty:
            let endpoint = try SSHDestination(target, port: options["--ssh-port"])
            let transport = remote ?? SSHTransport(destination: endpoint, options: options.all("--ssh-option"))
            destination = .ssh(endpoint, transport)
        default:
            throw UsageError("Pass exactly one of --out or --ssh.")
        }
        func url(_ option: String) throws -> URL? {
            guard let value = options[option] else { return nil }
            guard let url = httpsURL(value) else { throw UsageError("\(option) must be an absolute HTTPS URL.") }
            return url
        }
        ipaURL = try url("--ipa-url")
        manifestURL = try url("--manifest-url")
        commit = options["--commit"]
        switch (options["--notes"], options["--notes-file"]) {
        case (let text, nil): notes = text
        case (nil, let path?): notes = try String(contentsOfFile: path, encoding: .utf8)
        default: throw UsageError("Pass only one of --notes or --notes-file.")
        }
        guard let count = Int(options["--keep-builds"] ?? "2"), count > 0 else {
            throw UsageError("--keep-builds must be a positive integer.")
        }
        keepBuilds = count
        force = options.has("--force")
    }

    func publish() throws -> PublishResult {
        let files = FileManager.default
        let workspace = files.temporaryDirectory.appendingPathComponent("iosparkle-publish-\(UUID())", isDirectory: true)
        try files.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: workspace) }

        // Inspect, hash, and publish the same private snapshot of the IPA.
        let snapshot = workspace.appendingPathComponent("input.ipa")
        let source = archive.resolvingSymlinksInPath()
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CLIError("--ipa must name a regular file.")
        }
        try files.copyItem(at: source, to: snapshot)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: snapshot.path)
        let ipa = try IPA(archive: snapshot, unpackTo: workspace.appendingPathComponent("unpacked"), profileDecoder: profileDecoder)
        let fingerprint = try IPAFingerprint.read(snapshot)
        let feed = FeedDocument(
            ipa: ipa, fingerprint: fingerprint, manifestURL: manifestURL, commit: commit, notes: notes, date: Date()
        )
        let artifacts = try ChannelArtifacts(
            ipa: ipa, feed: feed, archive: snapshot, channel: channel, ipaURL: ipaURL, manifestURL: manifestURL
        )
        switch destination {
        case .local(let directory):
            try LocalChannel(directory: directory).publish(artifacts, keepBuilds: keepBuilds, force: force)
        case let .ssh(destination, transport):
            try RemoteChannel(destination: destination, transport: transport).publish(
                artifacts, workspace: workspace, keepBuilds: keepBuilds, force: force
            )
        }
        return PublishResult(
            channelURL: channel.url, destination: destination.description, bundleId: ipa.bundleId,
            version: ipa.version, build: ipa.build, sizeBytes: fingerprint.sizeBytes, sha256: fingerprint.sha256
        )
    }
}

struct ChannelArtifacts {
    static let staticNames = ["feed.json", "manifest.plist", "index.html"]

    let ipa: IPA
    private let archive: URL
    private let feedData: Data
    private let manifestData: Data
    private let page: String

    init(ipa: IPA, feed: FeedDocument, archive: URL, channel: ChannelURL, ipaURL: URL?, manifestURL: URL?) throws {
        self.ipa = ipa
        self.archive = archive
        feedData = Data((try encodeJSON(feed) + "\n").utf8)
        let validatedFeed = try FeedV1.decode(from: feedData)
        manifestData = OTAManifest.render(ipa: ipa, url: ipaURL ?? channel.file(ipa.filename))
        _ = try OTAManifest.ipaURL(from: manifestData, matching: validatedFeed)
        page = try InstallPage.render(ipa: ipa, feed: feed, channel: channel.url, manifest: manifestURL ?? channel.file("manifest.plist"))
    }

    func write(to directory: URL) throws -> [URL] {
        let ipaFile = directory.appendingPathComponent(ipa.filename)
        let manifestFile = directory.appendingPathComponent("manifest.plist")
        let pageFile = directory.appendingPathComponent("index.html")
        let feedFile = directory.appendingPathComponent("feed.json")
        try linkOrCopy(archive, to: ipaFile)
        try manifestData.write(to: manifestFile)
        try page.write(to: pageFile, atomically: false, encoding: .utf8)
        try feedData.write(to: feedFile)
        return [ipaFile, manifestFile, pageFile, feedFile]
    }

    func checkExistingFeed(_ data: Data?) throws {
        guard let data else { return }
        let existing: FeedV1
        do {
            existing = try FeedV1.decode(from: data)
        } catch {
            throw CLIError("Existing feed.json is invalid: \(error). Use --force to replace it.")
        }
        guard existing.bundleId == ipa.bundleId else {
            throw CLIError("Channel bundleId '\(existing.bundleId)' differs from IPA bundleId '\(ipa.bundleId)'. Use --force to override.")
        }
        guard ipa.build > existing.build else {
            throw CLIError("IPA build \(ipa.build) must be greater than Channel build \(existing.build). Use --force to override.")
        }
    }

    func retainedIPAs(from filenames: [String], keepBuilds: Int) -> [String] {
        let oldBuilds = filenames
            .filter { $0 != ipa.filename }
            .compactMap { name in Self.buildDigits(in: name).map { (name, $0) } }
            .sorted { lhs, rhs in
                if lhs.1.count != rhs.1.count { return lhs.1.count > rhs.1.count }
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0 < rhs.0
            }
        return oldBuilds.prefix(keepBuilds - 1).map(\.0)
    }

    static func buildDigits(in filename: String) -> Substring? {
        guard filename.hasPrefix("app-"), filename.hasSuffix(".ipa") else { return nil }
        let digits = filename.dropFirst(4).dropLast(4)
        guard digits.wholeMatch(of: #/[0-9]+/#) != nil else { return nil }
        return digits.drop(while: { $0 == "0" })
    }
}

func linkOrCopy(_ source: URL, to destination: URL) throws {
    let files = FileManager.default
    do {
        try files.linkItem(at: source, to: destination)
    } catch {
        try files.copyItem(at: source, to: destination)
    }
}
