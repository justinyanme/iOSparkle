import Foundation
import Testing
@testable import IOSparkleCLICore

struct FeedContractTests {
    private static let invalidFixtures = [
        "invalid-build-zero",
        "invalid-build-negative",
        "invalid-build-string",
        "invalid-missing-bundle-id",
        "invalid-non-https-manifest",
        "invalid-bad-sha256",
    ]

    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Tests/Fixtures/feed-v1", isDirectory: true)

    @Test func coversEveryGoldenFixture() throws {
        let filenames = try FileManager.default.contentsOfDirectory(atPath: fixtures.path)
            .filter { $0.hasSuffix(".json") }
        let tested = Self.invalidFixtures + [
            "valid-minimal", "valid-full", "unsupported-future-schema", "rfc3986-vectors",
        ]
        #expect(Set(filenames) == Set(tested.map { $0 + ".json" }))
    }

    @Test func decodesMinimalFeedAndResolvesDefaultManifest() throws {
        let feed = try FeedV1.decode(from: fixture("valid-minimal"))
        #expect(feed.schemaVersion == 1)
        #expect(feed.bundleId == "com.example.myapp.dev")
        #expect(feed.version == "1.4.0")
        #expect(feed.build == 118)
        #expect(feed.manifestURL == nil)
        #expect(feed.publishedAt == nil)
        #expect(feed.commit == nil)
        #expect(feed.minimumOSVersion == nil)
        #expect(feed.releaseNotes == nil)
        #expect(feed.sizeBytes == nil)
        #expect(feed.sha256 == nil)

        for channel in ["https://ota.example.com/my-app-dev", "https://ota.example.com/my-app-dev/"] {
            let channelURL = try #require(URL(string: channel))
            let manifestURL = feed.resolvedManifestURL(relativeTo: channelURL)
            #expect(manifestURL?.absoluteString == "https://ota.example.com/my-app-dev/manifest.plist")
        }
        let signedChannel = try #require(URL(string: "https://ota.example.com/a%2Fb?token=example#page"))
        #expect(feed.resolvedManifestURL(relativeTo: signedChannel)?.absoluteString == "https://ota.example.com/a%2Fb/manifest.plist")
    }

    @Test func decodesFullFeedWithAnUnknownField() throws {
        let feed = try FeedV1.decode(from: fixture("valid-full"))
        #expect(feed.schemaVersion == 1)
        #expect(feed.bundleId == "com.example.myapp.dev")
        #expect(feed.version == "1.4.0")
        #expect(feed.build == 118)
        #expect(feed.manifestURL?.absoluteString == "https://ota.example.com/my-app-dev/manifest.plist")
        #expect(feed.publishedAt == Date(timeIntervalSince1970: 1_796_463_000.125))
        #expect(feed.commit == "79806e2e")
        #expect(feed.minimumOSVersion == "17.0")
        #expect(feed.releaseNotes == "Plain-text summary")
        #expect(feed.sizeBytes == 25_629_710)
        #expect(feed.sha256 == "350930f5c6afe8738841fef0da90d968309033bcb5fb7e584bb96620e5df5a48")

        let otherChannel = try #require(URL(string: "https://ota.example.com/other"))
        #expect(feed.resolvedManifestURL(relativeTo: otherChannel) == feed.manifestURL)
    }

    @Test func distinguishesFutureSchemaFromMalformedData() throws {
        let future = try fixture("unsupported-future-schema")
        #expect(throws: FeedV1.SchemaError.unsupportedFutureSchema(2)) {
            try FeedV1.decode(from: future)
        }
        let differentLayout = Data(#"{"schemaVersion":42,"build":{"major":1}}"#.utf8)
        #expect(throws: FeedV1.SchemaError.unsupportedFutureSchema(42)) {
            try FeedV1.decode(from: differentLayout)
        }
        #expect(throws: DecodingError.self) {
            try FeedV1.decode(from: Data(#"{"schemaVersion":2"#.utf8))
        }
    }

    @Test(arguments: Self.invalidFixtures)
    func rejectsInvalidGoldenFeed(name: String) throws {
        let data = try fixture(name)
        #expect(throws: DecodingError.self) {
            try FeedV1.decode(from: data)
        }
    }

    @Test(arguments: [
        ("schemaVersion", "0"),
        ("schemaVersion", "2.0"),
        ("build", "118.0"),
        ("build", "118.5"),
        ("build", "118e0"),
        ("build", "true"),
        ("bundleId", #""""#),
        ("version", #""""#),
        ("manifestURL", #""https:manifest.plist""#),
        ("publishedAt", #""2026-12-05T09:30:00Zjunk""#),
        ("commit", "118"),
        ("commit", "null"),
        ("sizeBytes", "-1"),
        ("sizeBytes", "0.0"),
        ("sizeBytes", "9223372036854775808"),
    ])
    func rejectsInvalidWireValue(field: String, token: String) {
        let data = feed(overriding: field, with: token)
        #expect(throws: DecodingError.self) {
            try FeedV1.decode(from: data)
        }
    }

    @Test func decodesOffsetTimestampAndPreservesCommit() throws {
        let timestamp = feed(overriding: "publishedAt", with: #""2026-12-05T17:30:00+08:00""#)
        let commit = feed(overriding: "commit", with: #""  ""#)
        #expect(try FeedV1.decode(from: timestamp).publishedAt == Date(timeIntervalSince1970: 1_796_463_000))
        #expect(try FeedV1.decode(from: commit).commit == "  ")
    }

    @Test func acceptsInt64ByteCountsAndIgnoresUnknownValues() throws {
        let zero = feed(overriding: "sizeBytes", with: "0")
        let maximum = feed(overriding: "sizeBytes", with: "9223372036854775807")
        let unknown = feed(overriding: "extra", with: #"{"number":1e400,"string":"\"build\":118.0"}"#)
        #expect(try FeedV1.decode(from: zero).sizeBytes == 0)
        #expect(try FeedV1.decode(from: maximum).sizeBytes == Int64.max)
        #expect(try FeedV1.decode(from: unknown).build == 118)
    }

    @Test func matchesRFC3986VectorsAndRoundTripsEachManifest() throws {
        struct Vector: Decodable {
            let manifestURL: String
            let encodedURL: String
            let itmsURL: String
        }

        let vectors = try JSONDecoder().decode([Vector].self, from: fixture("rfc3986-vectors"))
        #expect(!vectors.isEmpty)
        for vector in vectors {
            let installURL = ITMSURLBuilder.installURL(for: vector.manifestURL)
            #expect(ITMSURLBuilder.percentEncode(vector.manifestURL) == vector.encodedURL)
            #expect(installURL == vector.itmsURL)

            let components = try #require(URLComponents(string: installURL))
            let items = try #require(components.queryItems)
            #expect(components.scheme == "itms-services")
            #expect(items.map(\.name) == ["action", "url"])
            #expect(items.first?.value == "download-manifest")
            let recovered = try #require(items.first { $0.name == "url" }?.value)
            #expect(recovered.utf8.elementsEqual(vector.manifestURL.utf8))
        }
    }

    @Test func encodesV1WithoutUnknownFieldsAndPreservesTimestamp() throws {
        let original = try FeedV1.decode(from: fixture("valid-full"))
        let encoded = try JSONEncoder().encode(original)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object.count == 11)
        #expect(object["futureHint"] == nil)
        #expect(object["publishedAt"] as? String == "2026-12-05T09:30:00.125Z")

        let decoded = try FeedV1.decode(from: encoded)
        #expect(decoded.publishedAt == original.publishedAt)
        #expect(decoded.manifestURL == original.manifestURL)
        #expect(decoded.sha256 == original.sha256)

        let precise = feed(overriding: "publishedAt", with: #""2026-12-05T17:30:00.123456789+08:00""#)
        let preciseFeed = try FeedV1.decode(from: precise)
        let encodedPrecise = try JSONEncoder().encode(preciseFeed)
        #expect(try FeedV1.decode(from: encodedPrecise).publishedAt == preciseFeed.publishedAt)
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(name + ".json"))
    }

    private func feed(overriding field: String, with token: String) -> Data {
        var fields = [
            "schemaVersion": "1",
            "bundleId": #""com.example.myapp.dev""#,
            "version": #""1.4.0""#,
            "build": "118",
        ]
        fields[field] = token
        let entries = fields.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",")
        return Data("{\(entries)}".utf8)
    }
}
