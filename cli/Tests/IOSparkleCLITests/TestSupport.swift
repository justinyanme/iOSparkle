import Foundation
import Testing
@testable import IOSparkleCLICore

final class TestDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("iosparkle-test-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

func permissions(of file: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    return try #require(attributes[.posixPermissions] as? Int)
}

extension CommandResult {
    func requireSuccessJSON() throws -> [String: Any] {
        #expect(exitCode == 0, "Stderr: \(stderr ?? "")")
        #expect(stderr == nil)
        let object = try #require(JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any])
        #expect(object["status"] as? String == "ok")
        return object
    }

    func expectFailure(_ reason: String) throws {
        #expect(exitCode != 0)
        #expect(stderr?.contains(reason) == true, "Stderr: \(stderr ?? "")")
        let object = try #require(JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any])
        #expect(object["status"] as? String == "error")
        #expect((object["error"] as? String)?.contains(reason) == true)
        #expect(object["nextBuild"] == nil)
    }
}
