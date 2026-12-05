import Foundation

/// The current release described by a Channel's v1 Feed.
struct FeedV1: Codable, Sendable {
    /// A newer schema may be ignored without treating the Feed as malformed.
    enum SchemaError: Error, Equatable {
        case unsupportedFutureSchema(Int)
    }

    let schemaVersion: Int
    let bundleId: String
    let version: String
    let build: Int
    let manifestURL: URL?
    private let timestamp: Timestamp?
    var publishedAt: Date? { timestamp?.date }
    let commit: String?
    let minimumOSVersion: String?
    let releaseNotes: String?
    let sizeBytes: Int64?
    let sha256: String?

    /// Decodes a Channel's UTF-8 JSON. Use this entry point to validate integer
    /// tokens, since a Decoder exposes their values without the original spelling.
    static func decode(from data: Data) throws -> Self {
        guard let json = String(data: data, encoding: .utf8) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected UTF-8 JSON."))
        }

        // JSONDecoder will decode integral decimals and exponents as Int. Mask those
        // number tokens as booleans so integer decoding rejects them. The first
        // alternative preserves complete JSON strings, including escaped quotes.
        let stringsOrNonIntegers = #/
            "(?:[^"\\]++|\\.)*+"
            |
            -?(?:0|[1-9][0-9]*)(?:\.[0-9]+(?:[eE][+-]?[0-9]+)?|[eE][+-]?[0-9]+)
            /#.matchingSemantics(.unicodeScalar)
        let integerCheckedJSON = json.replacing(stringsOrNonIntegers) { match in
            match.output.utf8.first == 0x22 ? String(match.output) : "false"
        }
        return try JSONDecoder().decode(Self.self, from: Data(integerCheckedJSON.utf8))
    }

    /// Uses the explicit manifest URL or resolves the default within the Channel directory.
    func resolvedManifestURL(relativeTo channelURL: URL) -> URL? {
        let directory = channelURL.appendingPathComponent("", isDirectory: true)
        return manifestURL ?? URL(string: "./manifest.plist", relativeTo: directory)?.absoluteURL
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, bundleId, version, build, manifestURL, commit
        case timestamp = "publishedAt"
        case minimumOSVersion, releaseNotes, sizeBytes, sha256
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try fields.decode(Int.self, forKey: .schemaVersion)
        if schemaVersion > 1 {
            throw SchemaError.unsupportedFutureSchema(schemaVersion)
        }
        guard schemaVersion == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: fields, debugDescription: "Expected schema version 1.")
        }

        bundleId = try fields.decode(String.self, forKey: .bundleId)
        guard !bundleId.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .bundleId, in: fields, debugDescription: "Expected a non-empty bundle identifier.")
        }
        version = try fields.decode(String.self, forKey: .version)
        guard !version.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: fields, debugDescription: "Expected a non-empty version.")
        }
        build = try fields.decode(Int.self, forKey: .build)
        guard build >= 1 else {
            throw DecodingError.dataCorruptedError(forKey: .build, in: fields, debugDescription: "Expected a positive build number.")
        }

        if let value = try fields.decodeOptional(String.self, forKey: .manifestURL) {
            guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
                throw DecodingError.dataCorruptedError(forKey: .manifestURL, in: fields, debugDescription: "Expected an absolute HTTPS URL.")
            }
            manifestURL = url
        } else {
            manifestURL = nil
        }
        timestamp = try fields.decodeOptional(Timestamp.self, forKey: .timestamp)
        commit = try fields.decodeOptional(String.self, forKey: .commit)
        minimumOSVersion = try fields.decodeOptional(String.self, forKey: .minimumOSVersion)
        releaseNotes = try fields.decodeOptional(String.self, forKey: .releaseNotes)
        sizeBytes = try fields.decodeOptional(Int64.self, forKey: .sizeBytes)
        if let sizeBytes, sizeBytes < 0 {
            throw DecodingError.dataCorruptedError(forKey: .sizeBytes, in: fields, debugDescription: "Expected a non-negative byte count.")
        }
        sha256 = try fields.decodeOptional(String.self, forKey: .sha256)
        if let sha256, sha256.wholeMatch(of: #/[0-9a-f]{64}/#) == nil {
            throw DecodingError.dataCorruptedError(forKey: .sha256, in: fields, debugDescription: "Expected 64 lowercase hexadecimal characters.")
        }
    }

    private struct Timestamp: Codable, Sendable {
        let date: Date
        // Preserve the wire value when encoding, including sub-millisecond precision.
        private let value: String

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            value = try container.decode(String.self)
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: value.contains("."))
            guard let date = value.uppercased().wholeMatch(of: format)?.output else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an ISO 8601 timestamp.")
            }
            self.date = date
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(value)
        }
    }
}

private extension KeyedDecodingContainer {
    /// Optional Feed fields may be omitted. A supplied value must have the declared type.
    func decodeOptional<Value: Decodable>(_ type: Value.Type, forKey key: Key) throws -> Value? {
        try contains(key) ? decode(type, forKey: key) : nil
    }
}
