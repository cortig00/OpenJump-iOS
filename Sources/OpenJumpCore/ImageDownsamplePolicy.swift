import Foundation

public struct ImagePixelSize: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Pure sizing/cost policy for the R1 image pipeline. Keeping this math in
/// Core lets tests pin aspect-preserving downsampling, bounds and cache limits
/// while the app layer uses CGImageSource off the main actor.
public enum ImageDownsamplePolicy {
    /// Smallest useful thumbnail edge (angles filmstrip, list rows).
    public static let thumbnailMaxPixel = 512
    /// Compact list-cell edge (84 pt × 3× ≈ 252 px) for mobility linked-angle
    /// thumbnails; bounds in-memory thumbnail state for many linked frames.
    public static let listThumbnailMaxPixel = 256
    /// Default cap for full-screen angle display / share-card images. Keeps
    /// large camera originals (e.g. 12 MP) from decoding at full resolution.
    public static let displayMaxPixel = 2048
    /// Decoded RGBA bytes used for NSCache cost accounting.
    public static let bytesPerPixel = 4
    /// Bounded decoded-image cache budget (32 MB, 64 entries).
    public static let cacheCostLimitBytes = 32 * 1024 * 1024
    public static let cacheCountLimit = 64

    /// Aspect-preserving fit inside `maxPixel` without upscaling. Returns nil
    /// for invalid source dimensions; maxPixel ≤ 0 falls back to the display cap.
    public static func fittedSize(
        sourceWidth: Int,
        sourceHeight: Int,
        maxPixel: Int = displayMaxPixel
    ) -> ImagePixelSize? {
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        let requested = maxPixel > 0 ? maxPixel : displayMaxPixel
        let longest = max(sourceWidth, sourceHeight)
        guard longest > requested else {
            return ImagePixelSize(width: sourceWidth, height: sourceHeight)
        }
        let scale = Double(requested) / Double(longest)
        let width = max(Int((Double(sourceWidth) * scale).rounded(.down)), 1)
        let height = max(Int((Double(sourceHeight) * scale).rounded(.down)), 1)
        return ImagePixelSize(width: width, height: height)
    }

    /// Clamp a requested max pixel edge to the source's longest edge.
    public static func boundedMaxPixel(
        _ requested: Int,
        sourceWidth: Int,
        sourceHeight: Int
    ) -> Int {
        let longest = max(sourceWidth, sourceHeight, 1)
        let positive = requested > 0 ? requested : displayMaxPixel
        return min(positive, longest)
    }

    /// Decoded RGBA cost; overflow-safe (saturates at Int.max).
    public static func cacheCostBytes(width: Int, height: Int) -> Int {
        guard width > 0, height > 0 else { return 0 }
        let (pixels, overflow1) = width.multipliedReportingOverflow(by: height)
        guard !overflow1 else { return Int.max }
        let (bytes, overflow2) = pixels.multipliedReportingOverflow(by: bytesPerPixel)
        return overflow2 ? Int.max : bytes
    }

    /// Whether an image is small enough to enter the bounded cache.
    public static func shouldCache(
        width: Int,
        height: Int,
        limitBytes: Int = cacheCostLimitBytes
    ) -> Bool {
        let cost = cacheCostBytes(width: width, height: height)
        return cost > 0 && cost <= max(limitBytes, 0)
    }
}
