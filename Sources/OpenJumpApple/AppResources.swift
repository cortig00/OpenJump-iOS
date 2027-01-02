#if os(iOS)
import Foundation
import SwiftUI
import UIKit

enum AppResources {
    /// Legacy jump illustration names (still returned by
    /// `ProtocolPresentation`) mapped to the Android `.webp` artworks.
    static let assetAliases: [String: String] = [
        "jump_cmj": "cmj_male",
        "jump_sj": "squat_jump_male",
        "jump_abalakov": "abalakov_jump_male",
        "jump_drop_jump": "drop_jump_male",
        "jump_unilateral_left": "unilateral_left_male",
        "jump_unilateral_right": "unilateral_right_male",
        "jump_horizontal": "horizontal_jump_male",
    ]

    private static let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 160
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static func image(named name: String) -> UIImage? {
        let resolved = assetAliases[name] ?? name
        let cacheKey = resolved as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        var loaded: UIImage?
        for ext in ["webp", "png"] {
            if let url = Bundle.module.url(forResource: resolved, withExtension: ext, subdirectory: "Images"),
               let img = UIImage(contentsOfFile: url.path) {
                loaded = img
                break
            }
        }
        if loaded == nil {
            for ext in ["webp", "png"] {
                if let url = Bundle.module.url(forResource: resolved, withExtension: ext),
                   let img = UIImage(contentsOfFile: url.path) {
                    loaded = img
                    break
                }
            }
        }
        if loaded == nil {
            loaded = UIImage(named: resolved, in: .module, with: nil) ?? UIImage(named: resolved)
        }
        if let loaded {
            let cost = loaded.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            imageCache.setObject(loaded, forKey: cacheKey, cost: cost)
        }
        return loaded
    }

    static func swiftUIImage(named name: String) -> Image {
        if let uiImage = image(named: name) {
            return Image(uiImage: uiImage)
        }
        return Image(name)
    }

    static func rawURL(named name: String, extension ext: String) -> URL? {
        if let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Raw") {
            return url
        }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }

    static func rawText(named name: String, extension ext: String) -> String? {
        guard let url = rawURL(named: name, extension: ext) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
#endif
