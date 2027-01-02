import Foundation

/// Pure roll-angle helpers for the jump camera horizon overlay.
public enum CameraHorizonLevel {
    /// Roll within ±2° counts as level for the overlay color/label.
    public static let levelToleranceDegrees: Double = 2.0

    public enum Tilt: String, Equatable, Sendable {
        case level
        case left
        case right
        case unknown
    }

    /// Wraps an arbitrary roll angle into (-180, 180].
    public static func normalizedRoll(_ degrees: Double) -> Double? {
        guard degrees.isFinite else { return nil }
        var value = degrees.truncatingRemainder(dividingBy: 360.0)
        if value <= -180.0 { value += 360.0 }
        if value > 180.0 { value -= 360.0 }
        return value
    }

    public static func isLevel(
        rollDegrees: Double,
        toleranceDegrees: Double = levelToleranceDegrees
    ) -> Bool {
        guard let normalized = normalizedRoll(rollDegrees) else { return false }
        let tolerance = toleranceDegrees.isFinite ? abs(toleranceDegrees) : levelToleranceDegrees
        return abs(normalized) <= tolerance
    }

    /// Direction the device is tilted relative to level. Positive roll tilts
    /// the top of the device to the right (clockwise), matching CoreMotion
    /// attitude roll around the viewing axis.
    public static func tilt(
        rollDegrees: Double,
        toleranceDegrees: Double = levelToleranceDegrees
    ) -> Tilt {
        guard let normalized = normalizedRoll(rollDegrees) else { return .unknown }
        if isLevel(rollDegrees: normalized, toleranceDegrees: toleranceDegrees) {
            return .level
        }
        return normalized > 0 ? .right : .left
    }

    /// Compact tilt label such as "Level" / "3° left"; nil for non-finite.
    /// Localized level/left/right templates are passed in by the caller.
    public static func tiltText(
        rollDegrees: Double,
        locale: Locale,
        levelText: String,
        leftFormat: String,
        rightFormat: String,
        toleranceDegrees: Double = levelToleranceDegrees
    ) -> String? {
        guard let normalized = normalizedRoll(rollDegrees) else { return nil }
        switch tilt(rollDegrees: normalized, toleranceDegrees: toleranceDegrees) {
        case .level:
            return levelText
        case .left, .right:
            let magnitude = abs(normalized)
            // Plain tenths rounding would print "2°" for 2.01–2.04° while
            // `tilt` says it is not level; show two decimals just outside the
            // tolerance so the spoken value never contradicts the level state.
            let tenths = (magnitude * 10).rounded() / 10
            let rounded: Double
            let fractionDigits: Int
            if magnitude > toleranceDegrees, tenths <= toleranceDegrees + 1e-9 {
                rounded = (magnitude * 100).rounded() / 100
                fractionDigits = 2
            } else if magnitude < 10 {
                rounded = tenths
                fractionDigits = 1
            } else {
                rounded = magnitude.rounded()
                fractionDigits = 0
            }
            let degrees = rounded.formatted(
                .number.precision(.fractionLength(fractionDigits...fractionDigits)).locale(locale)
            )
            return String(format: normalized > 0 ? rightFormat : leftFormat, degrees)
        case .unknown:
            return nil
        }
    }
}
