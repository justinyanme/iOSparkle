enum ITMSURLBuilder {
    /// Encodes a single query value using only RFC 3986 unreserved bytes.
    static func percentEncode(_ value: String) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var encoded: [UInt8] = []
        encoded.reserveCapacity(value.utf8.count)

        for byte in value.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x2E, 0x5F, 0x7E:
                encoded.append(byte)
            default:
                encoded.append(0x25)
                encoded.append(hex[Int(byte >> 4)])
                encoded.append(hex[Int(byte & 0x0F)])
            }
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    /// Wraps the entire manifest URL so one query-value decode recovers it exactly.
    static func installURL(for manifestURL: String) -> String {
        "itms-services://?action=download-manifest&url=\(percentEncode(manifestURL))"
    }
}
