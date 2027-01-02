#if os(iOS)
import ImageIO
import OpenJumpCore
import UIKit

/// R1 image pipeline: decodes PNG/JPEG data off the main actor via
/// `CGImageSource` thumbnail generation with EXIF/orientation transform and an
/// aspect-preserving pixel cap, then stores decoded `UIImage`s in a bounded
/// `NSCache` (32 MB / 64 entries). Memory warnings purge the cache; large
/// images that cannot fit the budget are still returned without caching.
final class ImageDownsampleCache: @unchecked Sendable {
    static let shared = ImageDownsampleCache()

    private let cache = NSCache<NSString, UIImage>()
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        cache.totalCostLimit = ImageDownsamplePolicy.cacheCostLimitBytes
        cache.countLimit = ImageDownsamplePolicy.cacheCountLimit
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.removeAll()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    /// Returns a cached or freshly downsampled image. `key` should identify the
    /// source file/content (e.g. stored angle image key); `maxPixel` is part of
    /// the cache key so thumbnail and full-display variants coexist.
    func image(
        for data: Data,
        key: String,
        maxPixel: Int = ImageDownsamplePolicy.displayMaxPixel
    ) async -> UIImage? {
        let edge = maxPixel > 0 ? maxPixel : ImageDownsamplePolicy.displayMaxPixel
        let cacheKey = "\(key)#\(edge)" as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.decode(data: data, maxPixel: edge)
        }.value
        guard let decoded else { return nil }
        let width = decoded.cgImage?.width ?? 0
        let height = decoded.cgImage?.height ?? 0
        if ImageDownsamplePolicy.shouldCache(width: width, height: height) {
            cache.setObject(
                decoded,
                forKey: cacheKey,
                cost: ImageDownsamplePolicy.cacheCostBytes(width: width, height: height)
            )
        }
        return decoded
    }

    /// Synchronous decode helper (called only from the detached decode task or
    /// tests); respects EXIF orientation via `kCGImageSourceCreateThumbnailWithTransform`.
    static func decode(data: Data, maxPixel: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(
            data as CFData, sourceOptions as CFDictionary
        ) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 1),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary
        ) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
#endif
