import Foundation
@testable import OpenJumpCore

/// Builds structurally valid PNG fixtures (signature, IHDR, IDAT, IEND with
/// real per-chunk CRC-32) so store/backup tests exercise the strict PNG walk.
enum PNGTestSupport {
    private static let crcTable: [UInt32] = {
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

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    static func chunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let typeBytes = Array(type.utf8)
        precondition(typeBytes.count == 4)
        let length = UInt32(payload.count)
        var bytes: [UInt8] = [
            UInt8((length >> 24) & 0xFF), UInt8((length >> 16) & 0xFF),
            UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF),
        ]
        bytes += typeBytes
        bytes += payload
        let crc = crc32(typeBytes + payload)
        bytes += [
            UInt8((crc >> 24) & 0xFF), UInt8((crc >> 16) & 0xFF),
            UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF),
        ]
        return bytes
    }

    static func png(
        width: UInt32 = 64,
        height: UInt32 = 48,
        extraBytes: Int = 0,
        includeIDAT: Bool = true,
        includeIEND: Bool = true
    ) -> Data {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        var ihdr: [UInt8] = []
        for value in [width, height] {
            ihdr += [
                UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
                UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF),
            ]
        }
        ihdr += [8, 6, 0, 0, 0]
        bytes += chunk("IHDR", ihdr)
        if includeIDAT {
            // Structurally valid chunk payload; the store validates PNG
            // structure/CRC only, not zlib decompression.
            let payload = [UInt8(0x78), UInt8(0x9C)] + [UInt8](repeating: 0xAB, count: extraBytes)
                + [0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
            bytes += chunk("IDAT", payload)
        }
        if includeIEND {
            bytes += chunk("IEND", [])
        }
        return Data(bytes)
    }
}
