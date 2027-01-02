import Foundation

public struct StoredZipEntry: Equatable, Sendable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public enum StoredZipError: Error, Equatable, Sendable {
    case invalidArchive
    case unsupportedFeature
    case invalidName(String)
    case duplicateEntry(String)
    case tooLarge
    case crcMismatch(String)
    case truncated
}

/// Minimal deterministic ZIP reader/writer for stored (uncompressed) entries.
///
/// The Apple media backup only stores already-compressed PNG/video files and a
/// small JSON manifest, so compression is unnecessary. Supporting only stored
/// entries with strict structural checks keeps the format dependency-free and
/// avoids ZIP traversal/compression-bomb hazards. The archive is still a
/// standard ZIP readable by Files/other tools.
public enum StoredZipArchive {
    private static let localSignature: UInt32 = 0x0403_4b50
    private static let centralSignature: UInt32 = 0x0201_4b50
    private static let endSignature: UInt32 = 0x0605_4b50
    private static let utf8Flag: UInt16 = 0x0800
    private static let minimumEndBytes = 22
    private static let maximumCommentBytes = 65_535

    public static func write(entries: [StoredZipEntry], maxBytes: Int = 64 * 1024 * 1024) throws -> Data {
        guard maxBytes >= 0, !entries.isEmpty else { throw StoredZipError.invalidArchive }
        var names = Set<String>()
        for entry in entries {
            guard !entry.name.isEmpty, names.insert(entry.name).inserted else {
                throw StoredZipError.duplicateEntry(entry.name)
            }
            guard isValidEntryName(entry.name) else { throw StoredZipError.invalidName(entry.name) }
        }

        var output = Data()
        output.reserveCapacity(entries.reduce(0) { $0 + $1.data.count + 46 + $1.name.utf8.count * 2 } + 22)
        var central = Data()
        central.reserveCapacity(entries.count * 60)
        let nameFlag = utf8Flag
        var localOffsets: [UInt32] = []

        for entry in entries {
            guard let nameBytes = entry.name.data(using: .utf8), nameBytes.count <= Int(UInt16.max),
                  entry.data.count <= Int(UInt32.max) else {
                throw StoredZipError.tooLarge
            }
            guard output.count + 30 + nameBytes.count + entry.data.count <= maxBytes else {
                throw StoredZipError.tooLarge
            }
            guard output.count <= Int(UInt32.max) else { throw StoredZipError.tooLarge }
            let offset = UInt32(output.count)
            localOffsets.append(offset)
            let crc = crc32(entry.data)
            appendUInt32(&output, localSignature)
            appendUInt16(&output, 20)
            appendUInt16(&output, nameFlag)
            appendUInt16(&output, 0)
            appendUInt16(&output, 0)
            appendUInt16(&output, 0x0021) // deterministic 1980-01-01
            appendUInt32(&output, crc)
            appendUInt32(&output, UInt32(entry.data.count))
            appendUInt32(&output, UInt32(entry.data.count))
            appendUInt16(&output, UInt16(nameBytes.count))
            appendUInt16(&output, 0)
            output.append(nameBytes)
            output.append(entry.data)
        }

        guard output.count <= Int(UInt32.max) else { throw StoredZipError.tooLarge }
        let centralStart = UInt32(output.count)
        for (index, entry) in entries.enumerated() {
            guard let nameBytes = entry.name.data(using: .utf8) else { throw StoredZipError.invalidName(entry.name) }
            let crc = crc32(entry.data)
            appendUInt32(&central, centralSignature)
            appendUInt16(&central, 20)
            appendUInt16(&central, 20)
            appendUInt16(&central, nameFlag)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0x0021)
            appendUInt32(&central, crc)
            appendUInt32(&central, UInt32(entry.data.count))
            appendUInt32(&central, UInt32(entry.data.count))
            appendUInt16(&central, UInt16(nameBytes.count))
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt32(&central, 0)
            appendUInt32(&central, localOffsets[index])
            central.append(nameBytes)
        }
        guard output.count + central.count + Int(minimumEndBytes) <= maxBytes,
              central.count <= Int(UInt32.max), entries.count <= Int(UInt16.max) else {
            throw StoredZipError.tooLarge
        }
        let centralSize = UInt32(central.count)
        output.append(central)

        appendUInt32(&output, endSignature)
        appendUInt16(&output, 0)
        appendUInt16(&output, 0)
        appendUInt16(&output, UInt16(entries.count))
        appendUInt16(&output, UInt16(entries.count))
        appendUInt32(&output, centralSize)
        appendUInt32(&output, centralStart)
        appendUInt16(&output, 0)
        return output
    }

    public static func read(
        _ data: Data,
        maxEntries: Int = 10_000,
        maxEntryBytes: Int = 16 * 1024 * 1024,
        maxTotalEntryBytes: Int = 64 * 1024 * 1024
    ) throws -> [StoredZipEntry] {
        guard maxEntries > 0, maxEntryBytes >= 0, maxTotalEntryBytes >= 0,
              data.count >= minimumEndBytes, data.count >= 4 else {
            throw StoredZipError.truncated
        }
        let bytes = [UInt8](data)
        let lowerBound = max(0, bytes.count - minimumEndBytes - maximumCommentBytes)
        var endOffset: Int?
        var eocdCursor = bytes.count - minimumEndBytes
        while eocdCursor >= lowerBound {
            if readUInt32(bytes, eocdCursor) == endSignature {
                let commentLength = Int(readUInt16(bytes, eocdCursor + 20))
                if eocdCursor + minimumEndBytes + commentLength == bytes.count {
                    endOffset = eocdCursor
                    break
                }
            }
            eocdCursor -= 1
        }
        guard let eocd = endOffset else { throw StoredZipError.invalidArchive }
        let diskNumber = readUInt16(bytes, eocd + 4)
        let centralDisk = readUInt16(bytes, eocd + 6)
        let entriesOnDisk = readUInt16(bytes, eocd + 8)
        let totalEntries = readUInt16(bytes, eocd + 10)
        let centralSize = Int(readUInt32(bytes, eocd + 12))
        let centralOffset = Int(readUInt32(bytes, eocd + 16))
        guard diskNumber == 0, centralDisk == 0, entriesOnDisk == totalEntries,
              totalEntries > 0, Int(totalEntries) <= maxEntries,
              totalEntries != UInt16.max,
              centralSize != Int(UInt32.max), centralOffset != Int(UInt32.max),
              centralOffset >= 0, centralSize >= 0,
              centralOffset <= eocd, centralSize <= eocd - centralOffset else {
            throw StoredZipError.invalidArchive
        }
        var entries: [StoredZipEntry] = []
        var names = Set<String>()
        var totalRead = 0
        var cursor = centralOffset
        let centralEnd = centralOffset + centralSize
        for _ in 0..<Int(totalEntries) {
            guard cursor + 46 <= centralEnd,
                  readUInt32(bytes, cursor) == centralSignature else {
                throw StoredZipError.invalidArchive
            }
            let flags = readUInt16(bytes, cursor + 8)
            let method = readUInt16(bytes, cursor + 10)
            let crc = readUInt32(bytes, cursor + 16)
            let compressedSize = Int(readUInt32(bytes, cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, cursor + 24))
            let nameLength = Int(readUInt16(bytes, cursor + 28))
            let extraLength = Int(readUInt16(bytes, cursor + 30))
            let commentLength = Int(readUInt16(bytes, cursor + 32))
            let diskStart = readUInt16(bytes, cursor + 34)
            let localOffset = Int(readUInt32(bytes, cursor + 42))
            guard (flags & ~utf8Flag) == 0, method == 0, diskStart == 0,
                  compressedSize == uncompressedSize,
                  compressedSize <= maxEntryBytes,
                  nameLength > 0, extraLength == 0, commentLength == 0,
                  cursor + 46 + nameLength <= centralEnd,
                  localOffset >= 0, localOffset + 30 <= centralOffset,
                  compressedSize != Int(UInt32.max) else {
                throw StoredZipError.unsupportedFeature
            }
            guard let name = String(
                data: Data(bytes[(cursor + 46)..<(cursor + 46 + nameLength)]), encoding: .utf8
            ), isValidEntryName(name) else {
                throw StoredZipError.invalidName("invalid archive entry")
            }
            guard names.insert(name).inserted else {
                throw StoredZipError.duplicateEntry(name)
            }
            guard readUInt32(bytes, localOffset) == localSignature,
                  readUInt16(bytes, localOffset + 6) == flags,
                  readUInt16(bytes, localOffset + 8) == method else {
                throw StoredZipError.invalidArchive
            }
            let localCrc = readUInt32(bytes, localOffset + 14)
            let localCompressed = Int(readUInt32(bytes, localOffset + 18))
            let localUncompressed = Int(readUInt32(bytes, localOffset + 22))
            let localNameLength = Int(readUInt16(bytes, localOffset + 26))
            let localExtraLength = Int(readUInt16(bytes, localOffset + 28))
            guard localCrc == crc, localCompressed == compressedSize,
                  localUncompressed == uncompressedSize,
                  localNameLength == nameLength, localExtraLength == 0 else {
                throw StoredZipError.invalidArchive
            }
            let localNameStart = localOffset + 30
            guard localNameStart + nameLength <= centralOffset,
                  Data(bytes[localNameStart..<(localNameStart + nameLength)]) == Data(name.utf8) else {
                throw StoredZipError.invalidArchive
            }
            let dataStart = localNameStart + nameLength
            guard dataStart + compressedSize <= centralOffset else {
                throw StoredZipError.truncated
            }
            guard totalRead <= maxTotalEntryBytes - compressedSize else {
                throw StoredZipError.tooLarge
            }
            totalRead += compressedSize
            let entryData = Data(bytes[dataStart..<(dataStart + compressedSize)])
            guard crc32(entryData) == crc else {
                throw StoredZipError.crcMismatch(name)
            }
            entries.append(StoredZipEntry(name: name, data: entryData))
            cursor += 46 + nameLength
        }
        guard cursor == centralEnd, centralEnd + minimumEndBytes <= bytes.count else {
            throw StoredZipError.invalidArchive
        }
        return entries
    }

    /// Archive names are restricted to the media-backup contract; this rejects
    /// absolute paths, traversal, backslashes, duplicates-by-encoding and
    /// arbitrary file names. Archived videos use
    /// `videos/<jump|encoder>/<lowercase uuid>/video.<safe ext>`.
    static func isValidEntryName(_ name: String) -> Bool {
        if name == "manifest.json" { return true }
        let prefix = "images/"
        if name.hasPrefix(prefix) {
            let key = String(name.dropFirst(prefix.count))
            return PrivateAngleImageStore.isValidKey(key)
        }
        return ArchivedVideoStore.parseArchiveEntryName(name) != nil
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value >> 16))
        data.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
