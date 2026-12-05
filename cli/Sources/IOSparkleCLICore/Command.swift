import Foundation

package enum Command {
    private static let usage = """
    Usage: iosparkle [--help | --version | <command>]

    Planned commands:
      next-build      Determine the next build number for a Channel
      publish         Publish a release to a Channel
      verify          Verify a published release
      audit-appstore  Run an App Store Audit on an archive or IPA
    """

    package static func run(arguments: [String]) -> Int32 {
        switch arguments {
        case [], ["--help"]:
            print(usage)
            return 0
        case ["--version"]:
            print("iosparkle 0.1.0-dev")
            return 0
        default:
            break
        }

        switch arguments[0] {
        case "next-build", "publish", "verify", "audit-appstore":
            writeError("iosparkle: \(arguments[0]) is not yet implemented.")
            return 69
        default:
            writeError("iosparkle: Unknown argument '\(arguments[0])'.\n\(usage)")
            return 64
        }
    }

    private static func writeError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
