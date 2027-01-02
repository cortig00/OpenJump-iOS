import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Typed failures of the private angle-image store.
public enum PrivateAngleImageStoreError: Error, Equatable, CustomStringConvertible, Sendable {
    case invalidKey(String)
    case invalidPNG
    case invalidDimensions
    case imageTooLarge(byteCount: Int)
    case totalQuotaExceeded
    case fileNotFound(key: String)
    case verificationFailed(key: String)
    case io(String)

    public var description: String {
        switch self {
        case .invalidKey(let key): return "Invalid angle image key: \(key)"
        case .invalidPNG: return "Data is not a valid PNG image"
        case .invalidDimensions: return "PNG dimensions are out of range"
        case .imageTooLarge(let count): return "Angle image exceeds per-image limit: \(count) bytes"
        case .totalQuotaExceeded: return "Angle image store quota exceeded"
        case .fileNotFound(let key): return "Angle image not found: \(key)"
        case .verificationFailed(let key): return "Angle image failed integrity verification: \(key)"
        case .io(let message): return "Angle image store I/O error: \(message)"
        }
    }
}

/// Header/integrity information extracted from PNG bytes without writing.
public struct AnglePNGInfo: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let byteCount: Int
    public let sha256: String

    public init(width: Int, height: Int, byteCount: Int, sha256: String) {
        self.width = width
        self.height = height
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

/// Metadata of one stored frozen-frame PNG.
public struct StoredAngleImageMetadata: Equatable, Sendable {
    public let key: String
    public let byteCount: Int64
    public let sha256: String
    public let width: Int
    public let height: Int
    public let mimeType: String

    public init(key: String, byteCount: Int64, sha256: String, width: Int, height: Int, mimeType: String = "image/png") {
        self.key = key
        self.byteCount = byteCount
        self.sha256 = sha256
        self.width = width
        self.height = height
        self.mimeType = mimeType
    }
}

/// Private store for frozen angle-frame PNGs. Keys are opaque canonical
/// lowercase-UUID filenames (`<uuid>.png`); path separators, `..` and
/// arbitrary names are rejected. Writes are atomic; total quota and
/// per-image limits are enforced; orphans can be reclaimed against the
/// set of keys referenced by persisted analyses. On Darwin the root
/// directory is excluded from backup. SHA-256 uses CryptoKit when
/// available and an identical pure-Swift implementation otherwise
/// (Linux), so digests match on both platforms.
public struct PrivateAngleImageStore: Sendable {
    public static let maxImageBytes = 16 * 1024 * 1024
    public static let maxTotalBytes = 256 * 1024 * 1024
    public static let maxDimension = 16_384

    public let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var root = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        #endif
    }

    public static func defaultStore() throws -> PrivateAngleImageStore {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        let directory = root
            .appendingPathComponent("OpenJump", isDirectory: true)
            .appendingPathComponent("AngleImages", isDirectory: true)
        return try PrivateAngleImageStore(directory: directory)
    }

    @discardableResult
    public func savePNG(
        _ data: Data,
        key: String = UUID().uuidString.lowercased() + ".png",
        projectedRemovalKeys: Set<String> = []
    ) throws -> StoredAngleImageMetadata {
        guard Self.isValidKey(key) else {
            throw PrivateAngleImageStoreError.invalidKey(key)
        }
        guard data.count <= Self.maxImageBytes else {
            throw PrivateAngleImageStoreError.imageTooLarge(byteCount: data.count)
        }
        let dimensions = try Self.pngDimensions(of: data)
        let existingTotal = try totalBytes(
            validPNGKeysOnly: true,
            excludingKeys: projectedRemovalKeys.union([key])
        )
        guard existingTotal + Int64(data.count) <= Int64(Self.maxTotalBytes) else {
            throw PrivateAngleImageStoreError.totalQuotaExceeded
        }
        let destination = directory.appendingPathComponent(key)
        do {
            try data.write(to: destination, options: [.atomic])
        } catch {
            throw PrivateAngleImageStoreError.io(String(describing: error))
        }
        return StoredAngleImageMetadata(
            key: key,
            byteCount: Int64(data.count),
            sha256: Self.sha256Hex(of: data),
            width: dimensions.width,
            height: dimensions.height
        )
    }

    public func fileURL(forKey key: String) throws -> URL {
        guard Self.isValidKey(key) else {
            throw PrivateAngleImageStoreError.invalidKey(key)
        }
        let url = directory.appendingPathComponent(key)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PrivateAngleImageStoreError.fileNotFound(key: key)
        }
        return url
    }

    public func read(key: String) throws -> Data {
        guard Self.isValidKey(key) else {
            throw PrivateAngleImageStoreError.invalidKey(key)
        }
        let url = directory.appendingPathComponent(key)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PrivateAngleImageStoreError.fileNotFound(key: key)
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw PrivateAngleImageStoreError.io(String(describing: error))
        }
    }

    /// Reads a stored image only after size and SHA-256 match the expected
    /// manifest metadata. Used by media backup export/preflight.
    public func readVerified(
        key: String,
        expectedSha256: String,
        expectedByteCount: Int64
    ) throws -> Data {
        let data = try read(key: key)
        guard Int64(data.count) == expectedByteCount,
              Self.sha256Hex(of: data) == expectedSha256 else {
            throw PrivateAngleImageStoreError.verificationFailed(key: key)
        }
        return data
    }

    /// True when the stored file exists with the expected digest and size.
    public func verify(key: String, expectedSha256: String, expectedByteCount: Int64) throws -> Bool {
        guard Self.isValidKey(key) else {
            throw PrivateAngleImageStoreError.invalidKey(key)
        }
        guard let data = try? read(key: key) else { return false }
        return Int64(data.count) == expectedByteCount && Self.sha256Hex(of: data) == expectedSha256
    }

    /// Copies a stored PNG to a fresh canonical key (default random UUID) and
    /// validates/writes it through `savePNG`. Used when a new angle-analysis
    /// revision must not reuse frame `image_key`s owned by a previously saved
    /// analysis (`angle_analysis_frames.image_key` is globally unique). The
    /// source file is left untouched.
    @discardableResult
    public func copyPNG(
        from key: String,
        newKey: String = UUID().uuidString.lowercased() + ".png",
        projectedRemovalKeys: Set<String> = []
    ) throws -> StoredAngleImageMetadata {
        guard Self.isValidKey(key) else {
            throw PrivateAngleImageStoreError.invalidKey(key)
        }
        let data = try read(key: key)
        return try savePNG(data, key: newKey, projectedRemovalKeys: projectedRemovalKeys)
    }

    public func delete(key: String) throws {
        guard Self.isValidKey(key) else {
            throw PrivateAngleImageStoreError.invalidKey(key)
        }
        let url = directory.appendingPathComponent(key)
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                throw PrivateAngleImageStoreError.io(String(describing: error))
            }
        }
    }

    /// Canonical PNG keys currently present in the store, without reading or
    /// decoding file contents.
    public func storedPNGKeys() throws -> Set<String> {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            )
        } catch {
            throw PrivateAngleImageStoreError.io(String(describing: error))
        }
        return Set(entries.map(\.lastPathComponent).filter(Self.isValidKey))
    }

    /// Deletes stored PNGs whose valid opaque keys are not referenced.
    /// Non-PNG files and invalidly-named files are left untouched.
    @discardableResult
    public func reclaimOrphans(referencedKeys: Set<String>) throws -> [String] {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            )
        } catch {
            throw PrivateAngleImageStoreError.io(String(describing: error))
        }
        var removed: [String] = []
        for url in entries where url.pathExtension == "png" {
            let key = url.lastPathComponent
            guard Self.isValidKey(key), !referencedKeys.contains(key) else { continue }
            try FileManager.default.removeItem(at: url)
            removed.append(key)
        }
        return removed.sorted()
    }

    // MARK: - Keys, PNG header, quota

    public static func isValidKey(_ key: String) -> Bool {
        guard key.hasSuffix(".png") else { return false }
        let stem = String(key.dropLast(4))
        return isCanonicalMobilityId(stem)
    }

    /// Standard PNG CRC-32 table (polynomial 0xEDB88320).
    private static let pngCRCTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) != 0 ? (0xEDB88320 ^ (value >> 1)) : (value >> 1)
            }
            table[index] = value
        }
        return table
    }()

    /// Validates the full PNG chunk structure: signature, IHDR first with
    /// valid dimensions, per-chunk CRC-32 over type+data, at least one IDAT,
    /// IEND last with zero length, and no trailing bytes. Reads `Data` in
    /// place (no full `[UInt8]` copy) and rejects truncated/corrupt images
    /// before they can be saved or restored.
    private static func pngDimensions(of data: Data) throws -> (width: Int, height: Int) {
        guard data.count >= 33 else { throw PrivateAngleImageStoreError.invalidPNG }
        return try data.withUnsafeBytes { raw -> (width: Int, height: Int) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            guard bytes.count >= 33, (0..<8).allSatisfy({ bytes[$0] == magic[$0] }) else {
                throw PrivateAngleImageStoreError.invalidPNG
            }
            func be32(_ offset: Int) -> UInt32 {
                (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
                    | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
            }
            func chunkTypeIs(_ offset: Int, _ type: [UInt8]) -> Bool {
                type.indices.allSatisfy { bytes[offset + $0] == type[$0] }
            }
            let ihdr: [UInt8] = [0x49, 0x48, 0x44, 0x52] // IHDR
            let idat: [UInt8] = [0x49, 0x44, 0x41, 0x54] // IDAT
            let iend: [UInt8] = [0x49, 0x45, 0x4E, 0x44] // IEND
            var offset = 8
            var chunkIndex = 0
            var width = 0
            var height = 0
            var sawIHDR = false
            var sawIDAT = false
            var sawIEND = false
            while offset < bytes.count {
                guard offset + 12 <= bytes.count else {
                    throw PrivateAngleImageStoreError.invalidPNG
                }
                let lengthValue = be32(offset)
                guard lengthValue <= UInt32(Int32.max) else {
                    throw PrivateAngleImageStoreError.invalidPNG
                }
                let length = Int(lengthValue)
                guard length >= 0, length <= bytes.count - offset - 12 else {
                    throw PrivateAngleImageStoreError.invalidPNG
                }
                let typeStart = offset + 4
                let dataStart = offset + 8
                let dataEnd = dataStart + length
                let crcOffset = dataEnd
                // PNG chunk type must be four ASCII letters; this also keeps
                // structural comparisons honest against malformed headers.
                for index in typeStart..<(typeStart + 4) {
                    let byte = bytes[index]
                    let isLetter = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                    guard isLetter else { throw PrivateAngleImageStoreError.invalidPNG }
                }
                var crc: UInt32 = 0xFFFF_FFFF
                for index in typeStart..<dataEnd {
                    crc = pngCRCTable[Int((crc ^ UInt32(bytes[index])) & 0xFF)] ^ (crc >> 8)
                }
                crc ^= 0xFFFF_FFFF
                guard crc == be32(crcOffset) else {
                    throw PrivateAngleImageStoreError.invalidPNG
                }
                if chunkIndex == 0 {
                    guard chunkTypeIs(typeStart, ihdr), length == 13 else {
                        throw PrivateAngleImageStoreError.invalidPNG
                    }
                    let w = be32(dataStart)
                    let h = be32(dataStart + 4)
                    guard w > 0, h > 0,
                          w <= UInt32(maxDimension), h <= UInt32(maxDimension) else {
                        throw PrivateAngleImageStoreError.invalidDimensions
                    }
                    width = Int(w)
                    height = Int(h)
                    sawIHDR = true
                } else if chunkTypeIs(typeStart, ihdr) {
                    throw PrivateAngleImageStoreError.invalidPNG
                } else if chunkTypeIs(typeStart, idat) {
                    guard sawIHDR, !sawIEND else {
                        throw PrivateAngleImageStoreError.invalidPNG
                    }
                    sawIDAT = true
                } else if chunkTypeIs(typeStart, iend) {
                    guard length == 0, sawIHDR, sawIDAT, !sawIEND else {
                        throw PrivateAngleImageStoreError.invalidPNG
                    }
                    sawIEND = true
                    offset = dataEnd + 4
                    guard offset == bytes.count else {
                        throw PrivateAngleImageStoreError.invalidPNG
                    }
                    break
                } else if !sawIHDR || sawIEND {
                    throw PrivateAngleImageStoreError.invalidPNG
                }
                offset = dataEnd + 4
                chunkIndex += 1
            }
            guard sawIHDR, sawIDAT, sawIEND, offset == bytes.count else {
                throw PrivateAngleImageStoreError.invalidPNG
            }
            return (width, height)
        }
    }

    /// Validates the full PNG chunk structure (signature, IHDR, CRC-32 per
    /// chunk, IDAT/IEND, no trailing bytes) and returns dimensions, byte count
    /// and digest. No file is written; save/backup restore use this before
    /// publishing.
    public static func inspectPNG(_ data: Data) throws -> AnglePNGInfo {
        let dimensions = try pngDimensions(of: data)
        return AnglePNGInfo(
            width: dimensions.width,
            height: dimensions.height,
            byteCount: data.count,
            sha256: sha256Hex(of: data)
        )
    }

    private func totalBytes(validPNGKeysOnly: Bool, excludingKeys: Set<String>) throws -> Int64 {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey]
            )
        } catch {
            throw PrivateAngleImageStoreError.io(String(describing: error))
        }
        var total: Int64 = 0
        for url in entries {
            let name = url.lastPathComponent
            if validPNGKeysOnly, !Self.isValidKey(name) { continue }
            if excludingKeys.contains(name) { continue }
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    // MARK: - SHA-256 (CryptoKit when available, pure Swift otherwise)

    public static func sha256Hex(of data: Data) -> String {
        #if canImport(CryptoKit)
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        PureSHA256.hexDigest(of: [UInt8](data))
        #endif
    }
}

/// Compact, verified SHA-256 (FIPS 180-4) used on platforms without
/// CryptoKit (Linux). Output is identical to CryptoKit's.
enum PureSHA256 {
    static func hexDigest(of bytes: [UInt8]) -> String {
        digest(of: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func digest(of message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        var padded = message
        let bitLength = UInt64(message.count) * 8
        padded.append(0x80)
        while padded.count % 64 != 56 { padded.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }

        func rotateRight(_ value: UInt32, _ amount: UInt32) -> UInt32 {
            (value >> amount) | (value << (32 - amount))
        }

        for chunkStart in stride(from: 0, to: padded.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for index in 0..<16 {
                let offset = chunkStart + index * 4
                w[index] = (UInt32(padded[offset]) << 24)
                    | (UInt32(padded[offset + 1]) << 16)
                    | (UInt32(padded[offset + 2]) << 8)
                    | UInt32(padded[offset + 3])
            }
            for index in 16..<64 {
                let s0 = rotateRight(w[index - 15], 7) ^ rotateRight(w[index - 15], 18) ^ (w[index - 15] >> 3)
                let s1 = rotateRight(w[index - 2], 17) ^ rotateRight(w[index - 2], 19) ^ (w[index - 2] >> 10)
                w[index] = w[index - 16] &+ s0 &+ w[index - 7] &+ s1
            }
            var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
            for index in 0..<64 {
                let sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
                let choice = (e & f) ^ (~e & g)
                let temp1 = hh &+ sum1 &+ choice &+ roundConstants[index] &+ w[index]
                let sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = sum0 &+ majority
                hh = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }
            h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d
            h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
        }

        var output: [UInt8] = []
        output.reserveCapacity(32)
        for value in h {
            output.append(UInt8((value >> 24) & 0xFF))
            output.append(UInt8((value >> 16) & 0xFF))
            output.append(UInt8((value >> 8) & 0xFF))
            output.append(UInt8(value & 0xFF))
        }
        return output
    }

    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
}
