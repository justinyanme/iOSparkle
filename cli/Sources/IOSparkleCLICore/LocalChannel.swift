import Darwin
import Foundation

struct LocalChannel {
    let directory: URL

    func publish(_ artifacts: ChannelArtifacts, keepBuilds: Int, force: Bool) throws {
        let files = FileManager.default
        let parent = directory.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let lock = parent.appendingPathComponent(".iosparkle-lock-\(directory.lastPathComponent)")
        do {
            try files.createDirectory(at: lock, withIntermediateDirectories: false)
        } catch {
            throw CLIError("Could not lock Channel directory '\(directory.path)': \(error.localizedDescription)")
        }
        defer { try? files.removeItem(at: lock) }

        let existing = try existingContents()
        if !force, let feed = existing?.first(where: { $0.lastPathComponent == "feed.json" }) {
            guard try feed.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CLIError("Existing feed.json must be a regular file. Use --force to replace it.")
            }
            try artifacts.checkExistingFeed(Data(contentsOf: feed))
        }
        let stage = parent.appendingPathComponent(".iosparkle-stage-\(UUID())", isDirectory: true)
        let attributes = try existing.map { _ in
            let original = try files.attributesOfItem(atPath: directory.path)
            return original[.posixPermissions].map { [FileAttributeKey.posixPermissions: $0] } ?? [:]
        }
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: attributes)
        defer { try? files.removeItem(at: stage) }

        if let existing {
            let regularFiles = try existing.filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
            let retained = Set(artifacts.retainedIPAs(from: regularFiles.map(\.lastPathComponent), keepBuilds: keepBuilds))
            for entry in existing {
                let name = entry.lastPathComponent
                let destination = stage.appendingPathComponent(name)
                if retained.contains(name) {
                    try linkOrCopy(entry, to: destination)
                } else if !ChannelArtifacts.staticNames.contains(name), ChannelArtifacts.buildDigits(in: name) == nil {
                    try files.copyItem(at: entry, to: destination)
                }
            }
        }
        _ = try artifacts.write(to: stage)
        if existing == nil {
            try files.moveItem(at: stage, to: directory)
        } else {
            // APFS can exchange non-empty directories in a single rename.
            guard renameatx_np(AT_FDCWD, stage.path, AT_FDCWD, directory.path, UInt32(RENAME_SWAP)) == 0 else {
                let reason = String(cString: strerror(errno))
                throw CLIError("Could not atomically replace Channel directory '\(directory.path)': \(reason)")
            }
        }
    }

    private func existingContents() throws -> [URL]? {
        let files = FileManager.default
        do {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CLIError("--out must be a directory.")
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
    }
}
