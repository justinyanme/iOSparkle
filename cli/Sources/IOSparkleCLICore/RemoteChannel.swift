import Foundation

struct SSHDestination {
    let host: String
    let path: String
    let parent: String
    let name: String
    let port: Int?

    var description: String { "\(host):\(path)" }

    init(_ target: String, port: String?) throws {
        // POSIX paths use the slash byte even when a combining mark follows it.
        let bytes = target.utf8
        guard let pathStart = bytes.firstIndex(of: 0x2F), pathStart != bytes.startIndex,
              bytes[bytes.index(before: pathStart)] == 0x3A else {
            throw UsageError("--ssh requires [user@]host:/remote/dir.")
        }
        let host = String(decoding: bytes[..<bytes.index(before: pathStart)], as: UTF8.self)
        let components = bytes[pathStart...].split(separator: 0x2F).map { String(decoding: $0, as: UTF8.self) }
        guard !host.hasPrefix("-"),
              host.wholeMatch(of: #/(?:[A-Za-z0-9_.-]+@)?(?:[A-Za-z0-9_.-]+|\[[0-9a-fA-F:]+\])/#) != nil,
              let name = components.last, !components.contains("."), !components.contains(".."),
              !target.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || $0.value == 0 })
        else { throw UsageError("--ssh requires [user@]host:/remote/dir with an absolute Channel directory.") }
        self.host = host
        self.name = name
        parent = "/" + components.dropLast().map { $0 + "/" }.joined()
        path = parent + name
        if let port {
            guard let value = Int(port), (1...65535).contains(value) else {
                throw UsageError("--ssh-port must be between 1 and 65535.")
            }
            self.port = value
        } else {
            self.port = nil
        }
    }
}

protocol RemoteTransport {
    func shell(_ script: String) throws -> Data
    func upload(_ files: [URL], to directory: String) throws
}

struct SSHTransport: RemoteTransport {
    let destination: SSHDestination
    let options: [String]

    private var sharedArguments: [String] {
        ["-o", "BatchMode=yes"] + options.flatMap { ["-o", $0] }
    }

    func shell(_ script: String) throws -> Data {
        let port = destination.port.map { ["-p", String($0)] } ?? []
        let host = destination.host.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        return try runProcess(
            "/usr/bin/ssh", sharedArguments + port + ["--", host, "sh -c \(shellQuote(script))"], label: "SSH Channel operation"
        )
    }

    func upload(_ files: [URL], to directory: String) throws {
        let port = destination.port.map { ["-P", String($0)] } ?? []
        try runProcess(
            "/usr/bin/scp",
            sharedArguments + port + ["--"] + files.map(\.path) + ["\(destination.host):\(directory)/"],
            label: "Upload Channel files"
        )
    }
}

struct RemoteChannel {
    let destination: SSHDestination
    let transport: any RemoteTransport

    func publish(_ artifacts: ChannelArtifacts, workspace: URL, keepBuilds: Int, force: Bool) throws {
        let token = UUID().uuidString
        let stage = destination.parent + ".iosparkle-stage-" + token
        let releasePrefix = ".iosparkle-release-" + destination.name + "-"
        let releaseName = releasePrefix + token
        let setup = """
        set -eu
        export LC_ALL=C
        parent=\(shellQuote(destination.parent))
        target=\(shellQuote(destination.path))
        name=\(shellQuote(destination.name))
        stage=\(shellQuote(stage))
        lock=\(shellQuote(destination.parent + ".iosparkle-lock-" + destination.name))
        owner="$lock/\(token)"
        """
        let ownedLock = """
        [ -d "$owner" ] || { printf '%s\n' 'The Channel publish lock was lost.' >&2; exit 1; }
        """
        let staged = workspace.appendingPathComponent("upload", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
        let upload = try artifacts.write(to: staged)

        defer {
            // Check ownership before cleaning up, including after an ambiguous SSH failure.
            _ = try? transport.shell(setup + "\n" + """
            if [ -d "$owner" ]; then
                rm -rf "$stage"
                rmdir "$owner" "$lock"
            fi
            """)
        }
        _ = try transport.shell(setup + "\n" + """
        mkdir -p "$parent"
        mkdir "$lock" || { printf '%s\n' 'Could not acquire the Channel publish lock.' >&2; exit 1; }
        mkdir "$owner" || { rmdir "$lock"; exit 1; }
        if [ ! -d "$target" ] && { [ -e "$target" ] || [ -L "$target" ]; }; then
            printf '%s\n' 'The remote Channel path must be a directory.' >&2
            exit 1
        fi
        mkdir "$stage"
        """)

        if !force {
            let existing = try transport.shell(setup + "\n" + ownedLock + "\n" + """
            feed="$target/feed.json"
            if [ -f "$feed" ] && [ ! -L "$feed" ]; then
                printf 'present\n'
                cat "$feed"
            elif [ -e "$feed" ] || [ -L "$feed" ]; then
                printf '%s\n' 'Existing feed.json must be a regular file. Use --force to replace it.' >&2
                exit 1
            else
                printf 'missing\n'
            fi
            """)
            let present = Data("present\n".utf8)
            if existing.starts(with: present) {
                try artifacts.checkExistingFeed(Data(existing.dropFirst(present.count)))
            } else if existing != Data("missing\n".utf8) {
                throw CLIError("Unexpected response while reading remote feed.json.")
            }
        }

        let inventory = try transport.shell(setup + "\n" + ownedLock + "\n" + """
        for entry in "$target"/app-*.ipa; do
            [ -f "$entry" ] && [ ! -L "$entry" ] || continue
            filename=${entry##*/}
            build=${filename#app-}
            build=${build%.ipa}
            case "$build" in ''|*[!0-9]*) continue ;; esac
            printf '%s\n' "$filename"
        done
        """)
        let names = String(decoding: inventory, as: UTF8.self).split(separator: "\n").map(String.init)
        let retained = artifacts.retainedIPAs(from: names, keepBuilds: keepBuilds)

        try transport.upload(upload, to: stage)
        let transfers = retained.map { filename in
            let source = "\"$target\"/\(shellQuote(filename))"
            let staged = "\"$stage\"/\(shellQuote(filename))"
            return "ln \(source) \(staged) || cp -p \(source) \(staged)"
        }.joined(separator: "\n")
        _ = try transport.shell(setup + "\n" + ownedLock + "\n" + """
        \(transfers)
        for entry in "$target"/* "$target"/.[!.]* "$target"/..?*; do
            [ -e "$entry" ] || [ -L "$entry" ] || continue
            filename=${entry##*/}
            case "$filename" in
                feed.json|manifest.plist|index.html) continue ;;
                app-*.ipa)
                    build=${filename#app-}
                    build=${build%.ipa}
                    case "$build" in ''|*[!0-9]*) ;; *) continue ;; esac
                    ;;
            esac
            cp -pPR "$entry" "$stage/"
        done

        release_name=\(shellQuote(releaseName))
        release="$parent$release_name"
        switch_dir=\(shellQuote(destination.parent + ".iosparkle-switch-" + token))
        mkdir "$switch_dir"
        cleanup() {
            if [ -L "$target" ] && [ "$(readlink "$target")" = "$release_name" ]; then
                rm -rf "$switch_dir" || :
            else
                if [ -d "$switch_dir/previous" ]; then
                    mv -f "$switch_dir/previous" "$target" || return
                fi
                rm -rf "$switch_dir" "$release" || :
            fi
        }
        trap cleanup 0
        trap 'exit 1' HUP INT TERM

        previous=''
        if [ -L "$target" ]; then previous=$(readlink "$target"); fi
        ln -s "$release_name" "$switch_dir/$name"
        mv -f "$stage" "$release"
        # A legacy directory needs a one-time migration before it can be switched by rename.
        if [ -d "$target" ] && [ ! -L "$target" ]; then
            mv -f "$target" "$switch_dir/previous"
        fi
        # Passing the parent as the destination derives the final name without
        # following an existing Channel symlink into its release directory.
        mv -f "$switch_dir/$name" "$parent"
        case "$previous" in
            \(shellQuote(releasePrefix))*)
                prior_token=${previous#\(shellQuote(releasePrefix))}
                case "$prior_token" in
                    ''|*[!0-9A-Fa-f-]*) ;;
                    *) rm -rf "$parent$previous" || : ;;
                esac
                ;;
        esac
        """)
    }
}

private func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
