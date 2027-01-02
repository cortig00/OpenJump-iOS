import Foundation

/// Playback/export speed policy shared by the jump viewer, saved review,
/// encoder review and video export. Slow motion changes only presentation
/// timestamps; scientific metrics always stay in the original source timeline.
public enum PlaybackSpeed {
    /// Supported presentation rates, fastest first.
    public static let supportedRates: [Double] = [1.0, 0.5, 0.25]

    /// Closest supported rate (invalid values fall back to 1×).
    public static func normalized(_ rate: Double) -> Double {
        guard rate.isFinite, rate > 0 else { return 1.0 }
        return supportedRates.min(by: { abs($0 - rate) < abs($1 - rate) }) ?? 1.0
    }

    public static func isSupported(_ rate: Double) -> Bool {
        rate.isFinite && supportedRates.contains { abs($0 - rate) < 1e-9 }
    }

    /// Display label: "1×", "0.5×", "0.25×". With a locale, decimal separators
    /// follow the locale (e.g. "0,5×") so VoiceOver/sighted labels agree.
    public static func label(_ rate: Double, locale: Locale? = nil) -> String {
        let value = normalized(rate)
        if let locale {
            let number = value.formatted(
                .number.precision(.fractionLength(0...2)).locale(locale)
            )
            return "\(number)×"
        }
        if abs(value - 1.0) < 1e-9 { return "1×" }
        if abs(value - 0.5) < 1e-9 { return "0.5×" }
        return "0.25×"
    }

    /// Maps a source-relative microsecond offset to the presentation timeline:
    /// slow motion stretches time (`relative / rate`), 1× is identity.
    /// Overflow-safe; output clamps to `Int64.max`.
    public static func outputUs(sourceRelativeUs: Int64, rate: Double) -> Int64 {
        let safeRate = normalized(rate)
        guard safeRate > 0 else { return max(sourceRelativeUs, 0) }
        let source = max(sourceRelativeUs, 0)
        let scaled = (Double(source) / safeRate).rounded()
        guard scaled.isFinite, scaled >= 0 else { return Int64.max }
        if scaled >= Double(Int64.max) { return Int64.max }
        return Int64(scaled)
    }

    public static func outputDurationUs(sourceDurationUs: Int64, rate: Double) -> Int64 {
        outputUs(sourceRelativeUs: sourceDurationUs, rate: rate)
    }

    /// Slow-motion exports (rate != 1×) are intentionally silent: audio is not
    /// resampled/stretched, so no misleading out-of-sync track is written.
    public static func supportsAudio(rate: Double) -> Bool {
        abs(normalized(rate) - 1.0) < 1e-9
    }
}
