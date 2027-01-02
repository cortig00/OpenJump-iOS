import Foundation

/// Video codecs the native exporter can emit. HEVC (H.265) is preferred when
/// the current device/writer accepts it; H.264 is always available as the
/// compatibility fallback.
public enum VideoExportCodec: String, Equatable, Sendable {
    case hevc
    case h264
}

public enum VideoExportCodecPolicy {
    /// HEVC reaches comparable visual quality at a lower bitrate than H.264.
    /// The base profile bitrate stays the H.264 target; HEVC uses 80% of it.
    public static let hevcBitrateFraction = 0.80

    /// Ordered codecs to attempt for a new export. Unknown encoder
    /// availability (`nil`) also tries HEVC first and falls back on rejection.
    public static func candidates(hevcSupported: Bool?) -> [VideoExportCodec] {
        switch hevcSupported {
        case .some(false): return [.h264]
        case .some(true), .none: return [.hevc, .h264]
        }
    }

    /// Fallback after a runtime writer/encoder rejection, or nil when H.264
    /// itself was rejected (no further fallback exists).
    public static func fallback(after codec: VideoExportCodec) -> VideoExportCodec? {
        switch codec {
        case .hevc: return .h264
        case .h264: return nil
        }
    }

    /// Target average bitrate for a codec, derived from the H.264 base.
    public static func targetBitrate(
        baseBitrateBps: Int,
        codec: VideoExportCodec
    ) -> Int {
        let base = max(baseBitrateBps, 1)
        switch codec {
        case .h264:
            return base
        case .hevc:
            return max(1, Int((Double(base) * hevcBitrateFraction).rounded()))
        }
    }
}
