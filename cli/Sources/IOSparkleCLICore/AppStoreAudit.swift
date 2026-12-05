import Darwin
import Foundation

struct AppStoreAudit {
    let profileDecoder: any ProvisioningProfileDecoding
    let symbolReader: any DSYMSymbolReading

    func run(path: String) throws -> Report {
        let input = URL(fileURLWithPath: path).standardizedFileURL
        guard let type = ArtifactType(rawValue: input.pathExtension.lowercased()) else {
            throw CLIError("Expected an .xcarchive, .ipa, or .app: \(input.path)")
        }
        let artifact = try canonicalURL(input)
        let values = try artifact.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        guard type == .ipa ? values.isRegularFile == true : values.isDirectory == true else {
            throw CLIError("Invalid .\(type.rawValue) artifact at \(input.path).")
        }

        let checks: Checks
        switch type {
        case .xcarchive:
            let products = artifact.appendingPathComponent("Products")
            try requireDirectory(products)
            let app = try singleApp(in: products.appendingPathComponent("Applications"))
            checks = audit(app: app, type: type, symbolRoot: artifact) {
                try dsymBundles(in: artifact.appendingPathComponent("dSYMs"))
            }
        case .ipa:
            checks = try withAuditWorkspace { workspace in
                try runProcess("/usr/bin/unzip", ["-qq", artifact.path, "-d", workspace.path], label: "Unpack IPA")
                let app = try singleApp(in: workspace.appendingPathComponent("Payload"))
                return audit(app: app, type: type, symbolRoot: workspace) {
                    let embedded = try walk(workspace, skippingDSYMs: true).filter(isDSYMBundle)
                    let stem = artifact.deletingPathExtension().lastPathComponent
                    let names: Set = [app.lastPathComponent, stem, stem + ".app", artifact.lastPathComponent]
                    return try embedded + siblingDSYMs(of: artifact, matching: names)
                }
            }
        case .app:
            checks = audit(app: artifact, inputAppName: input.lastPathComponent,
                           type: type, symbolRoot: artifact.deletingLastPathComponent()) {
                try siblingDSYMs(of: artifact, matching: [artifact.lastPathComponent])
            }
        }

        return Report(artifactPath: input.path, artifactType: type, checks: checks)
    }

    private func audit(
        app: URL, inputAppName: String? = nil, type: ArtifactType,
        symbolRoot: URL, dsymBundles: () throws -> [URL]
    ) -> Checks {
        let entries: [URL]
        let traversalErrors: [Finding]
        do {
            entries = try walk(app)
            traversalErrors = []
        } catch {
            entries = []
            traversalErrors = [Finding(path: ".", message: "Could not traverse the app bundle: \(error.localizedDescription)")]
        }
        let requiredPlist = app.appendingPathComponent("Info.plist")
        let plists = [requiredPlist] + entries.filter { $0.lastPathComponent == "Info.plist" && $0.path != requiredPlist.path }
        let profiles = entries.filter { $0.lastPathComponent == "embedded.mobileprovision" }
        return Checks(
            bundleTree: .checked(traversalErrors + scanBundleTree(entries, in: app, inputAppName: inputAppName)),
            infoPlist: .checked(traversalErrors + scanPlists(plists, in: app)),
            machOBytes: .checked(traversalErrors + scanMachOFiles(entries, in: app)),
            dsymSymbols: scanDSYMs(type: type, root: symbolRoot, bundles: dsymBundles),
            provisioningProfile: .checked(traversalErrors + scanProfiles(profiles, in: app))
        )
    }

    private func scanBundleTree(_ entries: [URL], in app: URL, inputAppName: String?) -> [Finding] {
        var findings: [Finding] = []
        let rootName = app.lastPathComponent
        let nameMessage = "Bundle entry name contains iOSparkle. Remove it from the App Store build."
        if containsIOSparkle(rootName) {
            findings.append(Finding(path: rootName, message: nameMessage))
        }
        if let inputAppName, inputAppName != rootName, containsIOSparkle(inputAppName) {
            findings.append(Finding(path: inputAppName, message: nameMessage))
        }
        for entry in entries {
            let path = relativePath(entry, to: app)
            if containsIOSparkle(entry.lastPathComponent) {
                findings.append(Finding(path: path, message: nameMessage))
            }
            do {
                let values = try entry.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard let isSymbolicLink = values.isSymbolicLink else {
                    throw CLIError("Could not determine the bundle entry type.")
                }
                guard isSymbolicLink else { continue }
                let destination = try FileManager.default.destinationOfSymbolicLink(atPath: entry.path)
                if containsIOSparkle(destination) {
                    findings.append(Finding(
                        path: path, message: "Symbolic link destination '\(destination)' contains iOSparkle. Remove the link from the App Store build."
                    ))
                }
                let target = try canonicalURL(entry)
                if pathInside(target, root: app) == nil {
                    findings.append(Finding(
                        path: path, message: "Symbolic link destination '\(destination)' must resolve strictly inside the app bundle."
                    ))
                }
            } catch {
                findings.append(Finding(path: path, message: "Could not verify symbolic link containment: \(error.localizedDescription)"))
            }
        }
        return findings
    }

    private func scanPlists(_ plists: [URL], in app: URL) -> [Finding] {
        var findings: [Finding] = []
        for plist in plists {
            let path = relativePath(plist, to: app)
            do {
                let file = try resolveBundleFile(plist, in: app)
                guard let fields = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
                    as? [String: Any] else {
                    throw CLIError("Expected a plist dictionary.")
                }
                let queries = fields["LSApplicationQueriesSchemes"] as? [Any] ?? []
                let urlTypes = fields["CFBundleURLTypes"] as? [Any] ?? []
                if queries.contains(where: isITMSScheme) {
                    findings.append(Finding(path: path, message: "Remove itms-services from LSApplicationQueriesSchemes."))
                }
                if urlTypes.contains(where: { type in
                    let schemes = (type as? [String: Any])?["CFBundleURLSchemes"] as? [Any] ?? []
                    return schemes.contains(where: isITMSScheme)
                }) {
                    findings.append(Finding(path: path, message: "Remove itms-services from CFBundleURLTypes/CFBundleURLSchemes."))
                }
            } catch {
                findings.append(Finding(path: path, message: "Could not read Info.plist: \(error.localizedDescription)"))
            }
        }
        return findings
    }

    private func scanMachOFiles(_ entries: [URL], in app: URL) -> [Finding] {
        entries.flatMap { entry -> [Finding] in
            let path = relativePath(entry, to: app)
            do {
                let values = try entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                // Bundle tree validation checks each link. The target file is scanned at its own path.
                guard values.isRegularFile == true, values.isSymbolicLink == false else { return [] }
                return try MachOScanner.scan(entry).map { hit in
                    Finding(path: path, message: "Found \(hit.count) raw byte match(es) for \(hit.marker). Remove the OTA code or strings and rebuild.",
                            marker: hit.marker, hitCount: hit.count)
                }
            } catch {
                return [Finding(path: path, message: "Could not scan file bytes: \(error.localizedDescription)")]
            }
        }
    }

    private func scanDSYMs(type: ArtifactType, root: URL, bundles: () throws -> [URL]) -> Check {
        let dsymBundles: [URL]
        do {
            dsymBundles = try bundles()
        } catch {
            return .checked([Finding(path: ".", message: "Could not locate companion dSYM bundles: \(error.localizedDescription)")])
        }
        if dsymBundles.isEmpty {
            if type == .xcarchive {
                return .checked([Finding(path: "dSYMs", message: "No dSYM bundles found. Set Debug Information Format to DWARF with dSYM File and re-archive.")])
            }
            return Check(status: .advisory, findings: [
                Finding(path: nil, message: "No companion dSYM bundles for this .\(type.rawValue). Run audit-appstore directly against the .xcarchive in CI.")
            ])
        }
        let findings = dsymBundles.flatMap { bundle -> [Finding] in
            let path = relativePath(bundle, to: root)
            do {
                let dwarfFiles = try dwarfFiles(in: bundle)
                guard !dwarfFiles.isEmpty else { throw CLIError("No DWARF files found.") }
                return dwarfFiles.compactMap { dwarf in
                    let dwarfPath = path + "/" + relativePath(dwarf, to: bundle)
                    do {
                        let raw = try symbolReader.mangledSymbols(in: dwarf)
                        let demangled = try symbolReader.demangle(raw)
                        let namespace = #/(^|[^\p{L}\p{N}_])iOSparkle\./#
                        let symbol = symbolLines(demangled).first { $0.contains(namespace) }
                            ?? symbolLines(raw).first { $0.contains("9iOSparkle") }
                        guard let symbol else { return nil }
                        return Finding(path: dwarfPath, message: "Found iOSparkle symbol '\(symbol)'. Remove iOSparkle from the App Store target.")
                    } catch {
                        return Finding(path: dwarfPath, message: "Could not inspect DWARF symbols: \(error.localizedDescription)")
                    }
                }
            } catch {
                return [Finding(path: path, message: "Could not locate DWARF files: \(error.localizedDescription)")]
            }
        }
        return .checked(findings)
    }

    private func scanProfiles(_ profiles: [URL], in app: URL) -> [Finding] {
        profiles.compactMap { profile in
            let path = relativePath(profile, to: app)
            do {
                let fields = try profileDecoder.decode(resolveBundleFile(profile, in: app))
                let entitlements = fields["Entitlements"] as? [String: Any] ?? [:]
                var violations: [String] = []
                if fields["ProvisionedDevices"] != nil { violations.append("ProvisionedDevices is present") }
                if isPlistTrue(fields["ProvisionsAllDevices"]) { violations.append("ProvisionsAllDevices is true") }
                if isPlistTrue(entitlements["get-task-allow"]) { violations.append("get-task-allow is true") }
                guard !violations.isEmpty else { return nil }
                return Finding(path: path, message: "\(violations.joined(separator: ", ")). A Development, Ad Hoc, or In-House build was submitted. Use App Store Distribution signing or an unsigned release archive.")
            } catch {
                return Finding(path: path, message: "Could not decode embedded.mobileprovision: \(error.localizedDescription)")
            }
        }
    }

    enum ArtifactType: String, Encodable {
        case xcarchive, ipa, app
    }

    struct Finding: Encodable {
        let path: String?
        let message: String
        var marker: String? = nil
        var hitCount: Int? = nil
    }

    struct Check: Encodable {
        enum Status: String, Encodable {
            case pass, fail, advisory

            var icon: String {
                switch self {
                case .pass: "✓"
                case .fail: "✗"
                case .advisory: "⚠"
                }
            }
        }

        let status: Status
        let passed: Bool
        let findings: [Finding]

        init(status: Status, findings: [Finding]) {
            self.status = status
            passed = status != .fail
            self.findings = findings
        }

        static func checked(_ findings: [Finding]) -> Self {
            Self(status: findings.isEmpty ? .pass : .fail, findings: findings)
        }
    }

    struct Checks: Encodable {
        let bundleTree: Check
        let infoPlist: Check
        let machOBytes: Check
        let dsymSymbols: Check
        let provisioningProfile: Check

        var ordered: [(String, Check)] {
            [
                ("Bundle tree", bundleTree),
                ("Info.plist hygiene", infoPlist),
                ("Mach-O raw bytes", machOBytes),
                ("dSYM symbols", dsymSymbols),
                ("Provisioning profiles", provisioningProfile),
            ]
        }
    }

    struct Report: Encodable {
        let artifactPath: String
        let artifactType: ArtifactType
        let passed: Bool
        let checks: Checks
        let advisories: [String]

        init(artifactPath: String, artifactType: ArtifactType, checks: Checks) {
            self.artifactPath = artifactPath
            self.artifactType = artifactType
            self.checks = checks
            passed = checks.ordered.allSatisfy { $0.1.passed }
            advisories = checks.ordered.filter { $0.1.status == .advisory }.flatMap { $0.1.findings.map(\.message) }
        }

        var humanReadable: String {
            var lines = ["App Store Audit \(passed ? "passed" : "failed") — \(artifactPath)"]
            for (name, check) in checks.ordered {
                lines.append("\(check.status.icon) \(name) [\(check.status.rawValue)]")
                for finding in check.findings {
                    lines.append("  \(finding.path.map { "\($0): " } ?? "")\(finding.message)")
                }
            }
            return lines.joined(separator: "\n")
        }
    }
}

protocol DSYMSymbolReading {
    func mangledSymbols(in dwarf: URL) throws -> Data
    func demangle(_ symbols: Data) throws -> Data
}

struct XcrunDSYMSymbolReader: DSYMSymbolReading {
    func mangledSymbols(in dwarf: URL) throws -> Data {
        try runProcess("/usr/bin/xcrun", ["nm", "-a", "-j", "-arch", "all", dwarf.path], label: "Read DWARF symbols")
    }

    func demangle(_ symbols: Data) throws -> Data {
        try withAuditWorkspace { workspace in
            // Feed nm output through a file so neither process can block on a full input pipe.
            let file = workspace.appendingPathComponent("symbols")
            try symbols.write(to: file)
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            return try runProcess("/usr/bin/xcrun", ["swift-demangle", "--compact"],
                                  standardInput: input, label: "Demangle Swift symbols")
        }
    }
}

private func symbolLines(_ output: Data) -> [Substring] {
    // nm -arch all interleaves architecture headings with the symbols.
    String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).filter { !$0.hasSuffix(":") }
}

private func isITMSScheme(_ value: Any) -> Bool {
    (value as? String)?.lowercased() == "itms-services"
}

private func containsIOSparkle(_ name: String) -> Bool {
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    if name.range(of: "iosparkle", options: options) != nil { return true }
    let asciiFolded = name.utf8.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
    return Data(asciiFolded).range(of: Data("iosparkle".utf8)) != nil
}

private func requireDirectory(_ url: URL) throws {
    let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink == false else {
        throw CLIError("Expected a directory at \(url.lastPathComponent).")
    }
}

private func resolveBundleFile(_ url: URL, in app: URL) throws -> URL {
    let resolved = try canonicalURL(url)
    guard pathInside(resolved, root: app) != nil,
          try resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
        throw CLIError("Expected a regular file inside the app bundle.")
    }
    return resolved
}

private func canonicalURL(_ url: URL) throws -> URL {
    // Foundation directory enumeration returns /private paths even when URL symlink resolution omits /private.
    guard let path = url.path.withCString({ realpath($0, nil) }) else {
        throw CLIError("Could not resolve \(url.lastPathComponent): \(String(cString: strerror(errno))).")
    }
    defer { free(path) }
    return URL(fileURLWithFileSystemRepresentation: path, isDirectory: url.hasDirectoryPath, relativeTo: nil)
}

private func relativePath(_ url: URL, to root: URL) -> String {
    pathInside(url, root: root) ?? url.lastPathComponent
}

private func pathInside(_ url: URL, root: URL) -> String? {
    let rootComponents = root.pathComponents
    let components = url.pathComponents
    guard components.count > rootComponents.count,
          components.starts(with: rootComponents, by: { $0.utf8.elementsEqual($1.utf8) }) else { return nil }
    return components.dropFirst(rootComponents.count).joined(separator: "/")
}

private func singleApp(in directory: URL) throws -> URL {
    try requireDirectory(directory)
    let apps = try children(of: directory).filter { $0.pathExtension.lowercased() == "app" }
    guard apps.count == 1, let app = apps.first else {
        throw CLIError("Expected exactly one .app in \(directory.lastPathComponent); found \(apps.count).")
    }
    try requireDirectory(app)
    return app
}

private func siblingDSYMs(of artifact: URL, matching names: Set<String>) throws -> [URL] {
    let parent = artifact.deletingLastPathComponent()
    let candidates = try dsymBundles(in: parent) + dsymBundles(in: parent.appendingPathComponent("dSYMs"))
    // Exact stems keep targets such as HostAppDev out of HostApp's audit.
    return candidates.filter { names.contains($0.deletingPathExtension().lastPathComponent) }
}

private func dsymBundles(in directory: URL) throws -> [URL] {
    do {
        try requireDirectory(directory)
        return try children(of: directory).filter(isDSYMBundle)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
        return []
    }
}

private func isDSYMBundle(_ url: URL) -> Bool {
    url.pathExtension.lowercased() == "dsym"
}

private func dwarfFiles(in bundle: URL) throws -> [URL] {
    var folder = bundle
    try requireDirectory(folder)
    for component in ["Contents", "Resources", "DWARF"] {
        folder.appendPathComponent(component)
        try requireDirectory(folder)
    }
    let files = try children(of: folder)
    for file in files {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false else {
            throw CLIError("Expected a regular DWARF file at \(file.lastPathComponent).")
        }
    }
    return files
}

private func children(of directory: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .sorted { $0.path < $1.path }
}

private func walk(_ root: URL, skippingDSYMs: Bool = false) throws -> [URL] {
    var enumerationError: (any Error)?
    let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
    guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, errorHandler: { _, error in
        enumerationError = error
        return false
    }) else {
        throw CLIError("Could not open \(root.lastPathComponent).")
    }
    var entries: [URL] = []
    for case let entry as URL in enumerator {
        entries.append(entry)
        if skippingDSYMs && isDSYMBundle(entry) { enumerator.skipDescendants() }
    }
    if let enumerationError { throw enumerationError }
    return entries.sorted { $0.path < $1.path }
}

private func withAuditWorkspace<T>(_ body: (URL) throws -> T) throws -> T {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent("iosparkle-audit-\(UUID())", isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    return try body(canonicalURL(directory))
}
