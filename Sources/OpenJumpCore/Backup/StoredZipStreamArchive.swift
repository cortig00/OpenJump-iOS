import Foundation

/// Source for one stored ZIP entry written by `StoredZipStreamWriter`.
public enum StoredZipSource: Sendable {
    case data(Data)
    case file(URL)
}

public struct StoredZipWriteEntry: Sendable {
    public let name: String
    public let source: StoredZipSource
    public let byteCount: Int64

    public init(name: String, data: Data) {
        self.name = name
        self.source = .data(data)
        self.byteCount = Int64(data.count)
    }

    public init(name: String, fileURL: URL) throws {
        let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 0 else {
            throw StoredZipError.invalidArchive
        }
        self.name = name
        self.source = .file(fileURL)
        self.byteCount = Int64(size)
    }
}

public struct StoredZipStreamEntry: Equatable, Sendable {
    public let name: String
    public let byteCount: Int64
    public let crc32: UInt32
    public let dataOffset: Int64
}

/// Streaming writer for stored (uncompressed) ZIP32 archives. Entry payloads
/// are copied in 1 MiB chunks so multi-hundred-MB archived videos never occupy
/// memory. The archive size is bounded below 4 GiB by the caller's limits
/// (ZIP32 offsets/sizes); payloads are already-compressed media and manifest
/// JSON. Callers write to a temporary file and move it into place on success.
public final class StoredZipStreamWriter {
    private let destination: URL
    private let handle: FileHandle
    private let maxTotalBytes: Int64
    private let maxEntryBytes: Int64
    private let maxEntries: Int
    private var names = Set<String>()
    private var centralRecords: [(name: String, crc: UInt32, size: UInt32, offset: UInt32)] = []
    private var offset: UInt64 = 0
    private var closed = false
    private var failed = false
    private var writeStarted = false

    public init(destination: URL, maxTotalBytes: Int64, maxEntryBytes: Int64, maxEntries: Int) throws {
        guard maxTotalBytes > 0, maxTotalBytes <= Int64(UInt32.max),
              maxEntryBytes >= 0, maxEntryBytes <= Int64(UInt32.max),
              maxEntries > 0, maxEntries <= 65_534 else {
            throw StoredZipError.tooLarge
        }
        self.destination = destination
        self.maxTotalBytes = maxTotalBytes
        self.maxEntryBytes = maxEntryBytes
        self.maxEntries = maxEntries
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        do {
            // Propagate the underlying OS error (e.g. ENOSPC) so export can
            // classify storage-full instead of collapsing it to unavailable.
            try Data().write(to: destination)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        do {
            self.handle = try FileHandle(forWritingTo: destination)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    deinit {
        if !closed { try? handle.close() }
    }

    /// Writes one entry. `tee` receives each payload chunk before it is written
    /// (used for streaming SHA-256 without a second file pass). Once an add
    /// fails the writer is poisoned: no further add/finish succeeds (callers
    /// discard the partial file).
    public func add(_ entry: StoredZipWriteEntry, tee: ((Data) -> Void)? = nil) throws {
        guard !closed, !failed else { throw StoredZipError.invalidArchive }
        writeStarted = false
        do {
            try addEntry(entry, tee: tee)
        } catch {
            // Validation failures before any write leave the writer usable;
            // an I/O/truncation failure after the local header began poisons
            // it so a later entry/finish can never publish a misaligned ZIP.
            if writeStarted { failed = true }
            throw error
        }
    }

    private func addEntry(_ entry: StoredZipWriteEntry, tee: ((Data) -> Void)?) throws {
        guard !closed, centralRecords.count < maxEntries else { throw StoredZipError.tooLarge }
        guard !entry.name.isEmpty, StoredZipArchive.isValidEntryName(entry.name),
              let nameBytes = entry.name.data(using: .utf8), nameBytes.count <= Int(UInt16.max),
              entry.byteCount >= 0 else {
            throw StoredZipError.invalidName(entry.name)
        }
        guard entry.byteCount <= maxEntryBytes, entry.byteCount <= Int64(UInt32.max) else {
            throw StoredZipError.tooLarge
        }
        guard !names.contains(entry.name) else {
            throw StoredZipError.duplicateEntry(entry.name)
        }
        let size = UInt64(entry.byteCount)
        let localHeaderSize = 30 + UInt64(nameBytes.count)
        guard offset + localHeaderSize + size <= UInt64(maxTotalBytes),
              offset <= UInt64(UInt32.max) else {
            throw StoredZipError.tooLarge
        }
        names.insert(entry.name)
        let localOffset = UInt32(offset)
        var header = Data()
        header.reserveCapacity(30 + nameBytes.count)
        Self.appendUInt32(&header, 0x0403_4b50)
        Self.appendUInt16(&header, 20)
        Self.appendUInt16(&header, 0x0800) // UTF-8
        Self.appendUInt16(&header, 0) // stored
        Self.appendUInt16(&header, 0)
        Self.appendUInt16(&header, 0x0021)
        Self.appendUInt32(&header, 0) // CRC patched after streaming
        Self.appendUInt32(&header, UInt32(entry.byteCount))
        Self.appendUInt32(&header, UInt32(entry.byteCount))
        Self.appendUInt16(&header, UInt16(nameBytes.count))
        Self.appendUInt16(&header, 0)
        header.append(nameBytes)
        writeStarted = true
        try handle.write(contentsOf: header)

        var crc = StreamingCRC32()
        var written: Int64 = 0
        switch entry.source {
        case .data(let data):
            guard Int64(data.count) == entry.byteCount else { throw StoredZipError.truncated }
            crc.update(data)
            tee?(data)
            try handle.write(contentsOf: data)
            written = Int64(data.count)
        case .file(let url):
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            while written < entry.byteCount {
                try Task.checkCancellation()
                let remaining = entry.byteCount - written
                guard let chunk = try input.read(upToCount: Int(min(Int64(1 << 20), remaining))), !chunk.isEmpty else {
                    throw StoredZipError.truncated
                }
                crc.update(chunk)
                tee?(chunk)
                try handle.write(contentsOf: chunk)
                written += Int64(chunk.count)
            }
            if let trailing = try input.read(upToCount: 1), !trailing.isEmpty {
                throw StoredZipError.invalidArchive
            }
        }
        guard written == entry.byteCount else { throw StoredZipError.truncated }
        let dataEnd = offset + localHeaderSize + size
        let crcValue = crc.value
        try handle.seek(toOffset: UInt64(localOffset) + 14)
        var crcData = Data()
        Self.appendUInt32(&crcData, crcValue)
        try handle.write(contentsOf: crcData)
        try handle.seek(toOffset: dataEnd)
        offset = dataEnd
        centralRecords.append((entry.name, crcValue, UInt32(entry.byteCount), localOffset))
    }

    /// Writes the central directory and EOCD, synchronizes and closes the file.
    @discardableResult
    public func finish() throws -> Int64 {
        guard !closed else { throw StoredZipError.invalidArchive }
        closed = true
        defer { try? handle.close() }
        guard !failed, !centralRecords.isEmpty else { throw StoredZipError.invalidArchive }
        guard offset <= UInt64(UInt32.max),
              centralRecords.count > 0, centralRecords.count <= 65_534 else {
            throw StoredZipError.tooLarge
        }
        var central = Data()
        central.reserveCapacity(centralRecords.count * 64)
        for record in centralRecords {
            guard let nameBytes = record.name.data(using: .utf8) else { throw StoredZipError.invalidName(record.name) }
            Self.appendUInt32(&central, 0x0201_4b50)
            Self.appendUInt16(&central, 20)
            Self.appendUInt16(&central, 20)
            Self.appendUInt16(&central, 0x0800)
            Self.appendUInt16(&central, 0)
            Self.appendUInt16(&central, 0)
            Self.appendUInt16(&central, 0x0021)
            Self.appendUInt32(&central, record.crc)
            Self.appendUInt32(&central, record.size)
            Self.appendUInt32(&central, record.size)
            Self.appendUInt16(&central, UInt16(nameBytes.count))
            Self.appendUInt16(&central, 0)
            Self.appendUInt16(&central, 0)
            Self.appendUInt16(&central, 0)
            Self.appendUInt16(&central, 0)
            Self.appendUInt32(&central, 0)
            Self.appendUInt32(&central, record.offset)
            central.append(nameBytes)
        }
        let centralStart = UInt32(offset)
        guard central.count <= Int(UInt32.max) else { throw StoredZipError.tooLarge }
        let total = Int64(offset) + Int64(central.count) + 22
        guard total <= maxTotalBytes, total <= Int64(UInt32.max) else { throw StoredZipError.tooLarge }
        var eocd = Data()
        Self.appendUInt32(&eocd, 0x0605_4b50)
        Self.appendUInt16(&eocd, 0)
        Self.appendUInt16(&eocd, 0)
        Self.appendUInt16(&eocd, UInt16(centralRecords.count))
        Self.appendUInt16(&eocd, UInt16(centralRecords.count))
        Self.appendUInt32(&eocd, UInt32(central.count))
        Self.appendUInt32(&eocd, centralStart)
        Self.appendUInt16(&eocd, 0)
        try handle.write(contentsOf: central)
        try handle.write(contentsOf: eocd)
        try handle.synchronize()
        return total
    }

    static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
    }

    static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value >> 16))
        data.append(UInt8(truncatingIfNeeded: value >> 24))
    }
}

/// Random-access streaming reader for stored ZIP32 archives. Only the central
/// directory is held in memory; entry payloads are read/extracted in chunks
/// with CRC verification. ZIP64/compressed/encrypted/unsafe archives reject.
public struct StoredZipStreamReader: Sendable {
    public let entries: [StoredZipStreamEntry]
    private let fileURL: URL

    private init(fileURL: URL, entries: [StoredZipStreamEntry]) {
        self.fileURL = fileURL
        self.entries = entries
    }

    public static func open(
        url: URL,
        maxEntries: Int,
        maxEntryBytes: Int64,
        maxTotalEntryBytes: Int64
    ) throws -> StoredZipStreamReader {
        guard maxEntries > 0, maxEntryBytes >= 0, maxTotalEntryBytes >= 0 else {
            throw StoredZipError.tooLarge
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let fileSizeValue = values.fileSize, fileSizeValue >= 22 else {
            throw StoredZipError.truncated
        }
        let fileSize = Int64(fileSizeValue)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        // Locate EOCD in the final 64 KiB + 22 bytes.
        let tailLength = Int(min(fileSize, Int64(22 + 65_535)))
        try handle.seek(toOffset: UInt64(fileSize - Int64(tailLength)))
        guard let tail = try handle.read(upToCount: tailLength), tail.count == tailLength else {
            throw StoredZipError.truncated
        }
        var eocdIndex: Int?
        var cursor = tailLength - 22
        while cursor >= 0 {
            if Self.u32(tail, cursor) == 0x0605_4b50 {
                let comment = Int(Self.u16(tail, cursor + 20))
                if cursor + 22 + comment == tailLength {
                    eocdIndex = cursor
                    break
                }
            }
            cursor -= 1
        }
        guard let eocd = eocdIndex else { throw StoredZipError.invalidArchive }
        let disk = Self.u16(tail, eocd + 4), centralDisk = Self.u16(tail, eocd + 6)
        let entriesOnDisk = Self.u16(tail, eocd + 8), totalEntries = Self.u16(tail, eocd + 10)
        let centralSize = Int64(Self.u32(tail, eocd + 12))
        let centralOffset = Int64(Self.u32(tail, eocd + 16))
        let eocdAbsolute = fileSize - Int64(tailLength) + Int64(eocd)
        guard disk == 0, centralDisk == 0, entriesOnDisk == totalEntries,
              totalEntries > 0, Int(totalEntries) <= maxEntries,
              totalEntries != UInt16.max,
              centralSize != Int64(UInt32.max), centralOffset != Int64(UInt32.max),
              centralOffset >= 0, centralSize > 0,
              centralOffset + centralSize == eocdAbsolute,
              centralSize <= Int64(maxEntries) * 4_096 + 65_536 else {
            throw StoredZipError.invalidArchive
        }
        try handle.seek(toOffset: UInt64(centralOffset))
        guard let central = try handle.read(upToCount: Int(centralSize)), Int64(central.count) == centralSize else {
            throw StoredZipError.truncated
        }
        var names = Set<String>()
        var result: [StoredZipStreamEntry] = []
        var totalData: Int64 = 0
        var position = 0
        for _ in 0..<Int(totalEntries) {
            guard position + 46 <= central.count, Self.u32(central, position) == 0x0201_4b50 else {
                throw StoredZipError.invalidArchive
            }
            let flags = Self.u16(central, position + 8)
            let method = Self.u16(central, position + 10)
            let crc = Self.u32(central, position + 16)
            let compressed = Int64(Self.u32(central, position + 20))
            let uncompressed = Int64(Self.u32(central, position + 24))
            let nameLength = Int(Self.u16(central, position + 28))
            let extraLength = Int(Self.u16(central, position + 30))
            let commentLength = Int(Self.u16(central, position + 32))
            let diskStart = Self.u16(central, position + 34)
            let localOffset = Int64(Self.u32(central, position + 42))
            guard (flags & ~0x0800) == 0, method == 0, diskStart == 0,
                  compressed == uncompressed, compressed != Int64(UInt32.max),
                  compressed >= 0, compressed <= maxEntryBytes,
                  nameLength > 0, extraLength == 0, commentLength == 0,
                  position + 46 + nameLength <= central.count,
                  localOffset >= 0, localOffset + 30 <= centralOffset else {
                throw StoredZipError.unsupportedFeature
            }
            guard let name = String(data: central.subdata(in: (position + 46)..<(position + 46 + nameLength)), encoding: .utf8),
                  StoredZipArchive.isValidEntryName(name), names.insert(name).inserted else {
                throw StoredZipError.invalidName("invalid archive entry")
            }
            guard totalData <= maxTotalEntryBytes - compressed else { throw StoredZipError.tooLarge }
            totalData += compressed

            // Validate local header and derive payload offset.
            try handle.seek(toOffset: UInt64(localOffset))
            guard let local = try handle.read(upToCount: 30), local.count == 30 else {
                throw StoredZipError.truncated
            }
            guard Self.u32(local, 0) == 0x0403_4b50,
                  Self.u16(local, 6) == flags,
                  Self.u16(local, 8) == method,
                  Self.u32(local, 14) == crc,
                  Int64(Self.u32(local, 18)) == compressed,
                  Int64(Self.u32(local, 22)) == uncompressed,
                  Int(Self.u16(local, 26)) == nameLength else {
                throw StoredZipError.invalidArchive
            }
            let extraLen = Int(Self.u16(local, 28))
            let nameStart = localOffset + 30
            let dataOffset = nameStart + Int64(nameLength) + Int64(extraLen)
            guard dataOffset + compressed <= centralOffset else { throw StoredZipError.truncated }
            try handle.seek(toOffset: UInt64(nameStart))
            guard let localName = try handle.read(upToCount: nameLength),
                  localName == Data(name.utf8) else {
                throw StoredZipError.invalidArchive
            }
            result.append(StoredZipStreamEntry(
                name: name, byteCount: compressed, crc32: crc, dataOffset: dataOffset
            ))
            position += 46 + nameLength
        }
        guard position == central.count else { throw StoredZipError.invalidArchive }
        return StoredZipStreamReader(fileURL: url, entries: result)
    }

    public func entry(named name: String) -> StoredZipStreamEntry? {
        entries.first { $0.name == name }
    }

    /// Reads one small entry fully (manifest/PNG) and verifies CRC + byte cap.
    public func readData(for entry: StoredZipStreamEntry, maxBytes: Int) throws -> Data {
        guard entry.byteCount >= 0, entry.byteCount <= Int64(maxBytes) else {
            throw StoredZipError.tooLarge
        }
        let data = try readPayload(entry, maxBytes: maxBytes)
        var crc = StreamingCRC32()
        crc.update(data)
        guard crc.value == entry.crc32 else { throw StoredZipError.crcMismatch(entry.name) }
        return data
    }

    /// Streams one entry to a new file, verifying CRC and exact byte count.
    /// `tee` receives each chunk (used for streaming SHA-256). Partial output
    /// is removed on failure.
    public func extract(
        entry: StoredZipStreamEntry,
        to destination: URL,
        tee: ((Data) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path),
              fm.createFile(atPath: destination.path, contents: nil) else {
            throw StoredZipError.invalidArchive
        }
        let output = try FileHandle(forWritingTo: destination)
        do {
            try streamPayload(entry) { chunk in
                try output.write(contentsOf: chunk)
                tee?(chunk)
            }
            try output.synchronize()
            try? output.close()
        } catch {
            try? output.close()
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    private func readPayload(_ entry: StoredZipStreamEntry, maxBytes: Int) throws -> Data {
        guard maxBytes >= 0, entry.byteCount <= Int64(maxBytes) else { throw StoredZipError.tooLarge }
        if entry.byteCount == 0 { return Data() }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(entry.dataOffset))
        guard let data = try handle.read(upToCount: Int(entry.byteCount)),
              Int64(data.count) == entry.byteCount else {
            throw StoredZipError.truncated
        }
        return data
    }

    private func streamPayload(
        _ entry: StoredZipStreamEntry, _ consume: (Data) throws -> Void
    ) throws {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(entry.dataOffset))
        var crc = StreamingCRC32()
        var remaining = entry.byteCount
        while remaining > 0 {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: Int(min(remaining, Int64(1 << 20)))),
                  !chunk.isEmpty else {
                throw StoredZipError.truncated
            }
            remaining -= Int64(chunk.count)
            crc.update(chunk)
            try consume(chunk)
        }
        guard crc.value == entry.crc32 else { throw StoredZipError.crcMismatch(entry.name) }
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base]) | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16) | (UInt32(data[base + 3]) << 24)
    }
}
