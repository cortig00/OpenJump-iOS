import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Incremental SHA-256 used to hash large archived videos without loading them
/// into memory. Uses CryptoKit where available (iOS) and an equivalent pure
/// Swift implementation on Linux/tests.
public struct StreamingSHA256: Sendable {
    #if canImport(CryptoKit)
    private var hasher = SHA256()
    #else
    private var state = PureSHA256State()
    #endif

    public init() {}

    public mutating func update(_ data: Data) {
        guard !data.isEmpty else { return }
        #if canImport(CryptoKit)
        hasher.update(data: data)
        #else
        state.update(Array(data))
        #endif
    }

    public mutating func update(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        #if canImport(CryptoKit)
        hasher.update(data: Data(bytes))
        #else
        state.update(bytes)
        #endif
    }

    public mutating func finalizeHex() -> String {
        #if canImport(CryptoKit)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        return state.finalizeHex()
        #endif
    }
}

/// Incremental CRC-32 (IEEE) over streamed bytes for stored ZIP entries.
public struct StreamingCRC32: Sendable {
    private var crc: UInt32 = 0xFFFF_FFFF

    public init() {}

    public mutating func update(_ data: Data) {
        for byte in data {
            crc = Self.table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
    }

    public var value: UInt32 { crc ^ 0xFFFF_FFFF }

    private static let table: [UInt32] = {
        (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }
    }()
}

#if !canImport(CryptoKit)
/// FIPS 180-4 SHA-256 incremental state for Linux tests. Produces identical
/// output to CryptoKit; verified against `PrivateAngleImageStore.sha256Hex`.
private struct PureSHA256State {
    private var h: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]
    private var buffer: [UInt8] = []
    private var bufferStart = 0
    private var totalBytes: UInt64 = 0

    mutating func update(_ bytes: [UInt8]) {
        totalBytes &+= UInt64(bytes.count)
        buffer.append(contentsOf: bytes)
        while buffer.count - bufferStart >= 64 {
            process(Array(buffer[bufferStart..<(bufferStart + 64)]))
            bufferStart += 64
        }
        // Compact once per update (1 MiB chunks in practice) instead of
        // removing 64 bytes per block, which would be O(n²).
        if bufferStart > 65_536 || bufferStart == buffer.count {
            buffer.removeFirst(bufferStart)
            bufferStart = 0
        }
    }

    mutating func finalizeHex() -> String {
        let bitLength = totalBytes &* 8
        var padded = Array(buffer[bufferStart...])
        padded.append(0x80)
        while padded.count % 64 != 56 { padded.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }
        for offset in stride(from: 0, to: padded.count, by: 64) {
            process(Array(padded[offset..<(offset + 64)]))
        }
        var output: [UInt8] = []
        output.reserveCapacity(32)
        for value in h {
            output.append(UInt8((value >> 24) & 0xFF))
            output.append(UInt8((value >> 16) & 0xFF))
            output.append(UInt8((value >> 8) & 0xFF))
            output.append(UInt8(value & 0xFF))
        }
        return output.map { String(format: "%02x", $0) }.joined()
    }

    private mutating func process(_ block: [UInt8]) {
        var w = [UInt32](repeating: 0, count: 64)
        for index in 0..<16 {
            let offset = index * 4
            w[index] = (UInt32(block[offset]) << 24)
                | (UInt32(block[offset + 1]) << 16)
                | (UInt32(block[offset + 2]) << 8)
                | UInt32(block[offset + 3])
        }
        func rotateRight(_ value: UInt32, _ amount: UInt32) -> UInt32 {
            (value >> amount) | (value << (32 - amount))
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
            let temp1 = hh &+ sum1 &+ choice &+ Self.roundConstants[index] &+ w[index]
            let sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = sum0 &+ majority
            hh = g; g = f; f = e; e = d &+ temp1
            d = c; c = b; b = a; a = temp1 &+ temp2
        }
        h[0] &+= a; h[1] &+= b; h[2] &+= c; h[3] &+= d
        h[4] &+= e; h[5] &+= f; h[6] &+= g; h[7] &+= hh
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
#endif
