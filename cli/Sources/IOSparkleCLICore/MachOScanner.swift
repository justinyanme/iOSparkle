import Foundation

enum MachOScanner {
    private static let markers = ["iosparkle", "itms-services", "download-manifest"]
    private static let needles = markers.map { Data($0.utf8) }
    private static let chunkSize = 256 * 1024
    private static let overlapSize = markers.map(\.utf8.count).max()! - 1

    struct Hit {
        let marker: String
        let count: Int
    }

    static func scan(_ url: URL) throws -> [Hit] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try isMachO(file) else { return [] }
        try file.seek(toOffset: 0)

        var counts = Array(repeating: 0, count: needles.count)
        var overlap = Data()
        while var chunk = try file.read(upToCount: chunkSize), !chunk.isEmpty {
            chunk.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                for index in bytes.indices where (0x41...0x5A).contains(bytes[index]) {
                    bytes[index] += 0x20
                }
            }
            let overlapCount = overlap.count
            var window = overlap
            window.append(chunk)
            for (index, needle) in needles.enumerated() {
                // Ignore matches already counted in the previous chunk.
                var start = max(0, overlapCount - needle.count + 1)
                while let match = window.range(of: needle, in: start..<window.count) {
                    counts[index] += 1
                    start = match.lowerBound + 1
                }
            }
            overlap = Data(window.suffix(overlapSize))
        }
        return zip(markers, counts).compactMap { marker, count in
            count == 0 ? nil : Hit(marker: marker, count: count)
        }
    }

    private static func isMachO(_ file: FileHandle) throws -> Bool {
        guard let header = try file.read(upToCount: 8), header.count >= 4 else { return false }
        let magic = integer(UInt32.self, from: header, at: 0, littleEndian: false)
        switch magic {
        case 0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE:
            return true
        case 0xCAFEBABE, 0xBEBAFECA, 0xCAFEBABF, 0xBFBAFECA:
            guard header.count == 8 else { return false }
            return try hasFatSlices(file, header: header, littleEndian: magic == 0xBEBAFECA || magic == 0xBFBAFECA,
                                    is64Bit: magic == 0xCAFEBABF || magic == 0xBFBAFECA)
        default:
            return false
        }
    }

    private static func hasFatSlices(_ file: FileHandle, header: Data, littleEndian: Bool, is64Bit: Bool) throws -> Bool {
        // Java class files share FAT_MAGIC. Require a plausible architecture table and in-file slices.
        let count = Int(integer(UInt32.self, from: header, at: 4, littleEndian: littleEndian))
        guard (1...64).contains(count) else { return false }
        let tableSize = count * (is64Bit ? 32 : 20)
        guard let table = try file.read(upToCount: tableSize), table.count == tableSize else { return false }
        let firstSliceOffset = UInt64(header.count + tableSize)
        let fileSize = try file.seekToEnd()
        for offset in stride(from: 0, to: table.count, by: tableSize / count) {
            let sliceOffset: UInt64
            let sliceSize: UInt64
            if is64Bit {
                sliceOffset = integer(UInt64.self, from: table, at: offset + 8, littleEndian: littleEndian)
                sliceSize = integer(UInt64.self, from: table, at: offset + 16, littleEndian: littleEndian)
            } else {
                sliceOffset = UInt64(integer(UInt32.self, from: table, at: offset + 8, littleEndian: littleEndian))
                sliceSize = UInt64(integer(UInt32.self, from: table, at: offset + 12, littleEndian: littleEndian))
            }
            guard sliceOffset >= firstSliceOffset, sliceOffset < fileSize,
                  sliceSize > 0, sliceSize <= fileSize - sliceOffset else { return false }
        }
        return true
    }

    private static func integer<T: FixedWidthInteger>(
        _ type: T.Type, from bytes: Data, at offset: Int, littleEndian: Bool
    ) -> T {
        let value = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) }
        return littleEndian ? T(littleEndian: value) : T(bigEndian: value)
    }
}
