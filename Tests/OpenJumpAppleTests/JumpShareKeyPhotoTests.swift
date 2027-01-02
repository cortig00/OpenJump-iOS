#if os(iOS)
import AVFoundation
import CoreGraphics
import UIKit
import XCTest
@testable import OpenJumpApple
@testable import OpenJumpCore

/// iOS regression for the R2 High finding: takeoff/landing marks are rounded
/// µs values; for a 600-timescale `.mov` fixture the landing mark (frame 3,
/// native 50/600 = 83,333.333 µs) rounds DOWN to 83,333, inside the previous
/// frame's display interval. The request adds 1 µs with zero tolerance so
/// AVAssetImageGenerator returns the intended frame, and the actual-time
/// guard still rejects adjacent frames. Decoded frame IDs verify the landing
/// photo is frame 3 (ID 4), not the previous frame 2 (ID 3). (Compiled for
/// iOS with the package; run on macOS/Xcode or device.)
final class JumpShareKeyPhotoTests: XCTestCase {
    func testRoundedDownAndRoundedUpMarksBothYieldIntendedNativeFrames() async throws {
        let sourceURL = try await MediaFixtureFactory.make(cadence: .variable)
        let directory = sourceURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let takeoff = JumpEventMark(
            kind: .takeoff, frameIndex: 1, ptsUs: 16_667, previousPtsUs: 0, nextPtsUs: 50_000
        )
        let landing = JumpEventMark(
            kind: .landing, frameIndex: 3, ptsUs: 83_333, previousPtsUs: 50_000, nextPtsUs: 150_000
        )
        let photos = await JumpShareKeyPhotoLoader.load(
            videoURL: sourceURL, events: [takeoff, landing]
        )
        XCTAssertEqual(photos.map(\.role), [.takeoff, .landing], "both rounded-up and rounded-down marks must yield photos")
        XCTAssertEqual(photos.map(\.ptsUs), [16_667, 83_333])
        for photo in photos {
            XCTAssertEqual(photo.image.size.width, 320, accuracy: 0.5)
            XCTAssertEqual(photo.image.size.height, 240, accuracy: 0.5)
        }
        // Fixture frame IDs: takeoff frameIndex 1 -> ID 2; landing
        // frameIndex 3 -> ID 4. ID 3 would mean the previous frame was used.
        let takeoffPhoto = try XCTUnwrap(photos.first { $0.role == .takeoff })
        let landingPhoto = try XCTUnwrap(photos.first { $0.role == .landing })
        XCTAssertEqual(try decodedID(takeoffPhoto.image), 2)
        XCTAssertEqual(try decodedID(landingPhoto.image), 4, "rounded-down landing mark must yield its own frame, not the previous one")
    }

    private func decodedID(_ image: UIImage) throws -> Int {
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        return try pixels.withUnsafeMutableBytes { storage in
            let context = try XCTUnwrap(CGContext(
                data: storage.baseAddress, width: cgImage.width, height: cgImage.height,
                bitsPerComponent: 8, bytesPerRow: cgImage.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            context.interpolationQuality = .none
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            var result = 0
            for bit in 0..<3 {
                let x = Int(Double(40 + bit * 40 + 20) * Double(cgImage.width) / Double(MediaFixtureFactory.width))
                let y = Int(Double(120) * Double(cgImage.height) / Double(MediaFixtureFactory.height))
                let offset = (y * cgImage.width + x) * 4
                let brightness = (Int(storage[offset]) + Int(storage[offset + 1]) + Int(storage[offset + 2])) / 3
                XCTAssertTrue(brightness < 55 || brightness > 200, "uncertain lossy sample at bit \(bit): \(brightness)")
                if brightness > 200 { result |= (1 << bit) }
            }
            return result
        }
    }

    func testCancelledTaskYieldsNoOrPartialPhotosWithoutHanging() async throws {
        let sourceURL = try await MediaFixtureFactory.make(cadence: .variable)
        let directory = sourceURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mark = JumpEventMark(
            kind: .takeoff, frameIndex: 1, ptsUs: 16_667, previousPtsUs: 0, nextPtsUs: 50_000
        )
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await JumpShareKeyPhotoLoader.load(videoURL: sourceURL, events: [mark])
        }
        let photos = await task.value
        XCTAssertTrue(photos.isEmpty, "already-cancelled load must return immediately with no photos")
    }
}
#endif
