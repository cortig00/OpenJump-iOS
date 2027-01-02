import Foundation

/// Validation and unit-aware input logic for direct manual standing-long-jump
/// distances (tape measure / mat). Persistence is metric-only: a horizontal
/// assessment with one `DISTANCE_M` metric and no calibration/spatial rows.
public enum HorizontalManualDistance {
    public static let validRangeM: ClosedRange<Double> =
        HorizontalJumpDraft.minManualDistanceM...HorizontalJumpDraft.maxManualDistanceM
    /// Tolerance used by the UI to recognize a unit rebase as the same saved
    /// distance (three-decimal display round trip is < 0.5 mm).
    public static let rebaseToleranceM: Double = 0.0005

    public static func validate(_ meters: Double) throws -> Double {
        guard meters.isFinite, validRangeM.contains(meters) else {
            throw HorizontalJumpError.validationFailed("Enter a distance within the allowed range.")
        }
        return meters
    }

    public static func isValid(_ meters: Double) -> Bool {
        meters.isFinite && validRangeM.contains(meters)
    }

    public static func formatMeters(
        _ meters: Double,
        unit: HorizontalDistanceUnit,
        locale: Locale
    ) -> String {
        let display = MeasurementPresentation.horizontalDistance(meters, as: unit)
        return EncoderLoadInput.formatDisplayValue(display, locale: locale)
    }

    /// Unit-change display text: up to three decimals, rounded inward to the
    /// valid range so the rebased text always parses valid.
    public static func formatRebasedMeters(
        _ meters: Double,
        unit: HorizontalDistanceUnit,
        locale: Locale
    ) -> String {
        let display = MeasurementPresentation.horizontalDistance(meters, as: unit)
        let lower = MeasurementPresentation.horizontalDistance(validRangeM.lowerBound, as: unit)
        let upper = MeasurementPresentation.horizontalDistance(validRangeM.upperBound, as: unit)
        let rounded = (display * 1000).rounded() / 1000
        let clamped = min(max(rounded, ceil(lower * 1000) / 1000), floor(upper * 1000) / 1000)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 3
        if let text = formatter.string(from: NSNumber(value: clamped)), !text.isEmpty {
            return text
        }
        return EncoderLoadInput.formatDisplayValue(clamped, locale: locale)
    }

    /// Inclusive display bounds in the current unit, formatted for messages.
    public static func rangeLabels(
        unit: HorizontalDistanceUnit,
        locale: Locale
    ) -> (min: String, max: String) {
        let minDisplay = MeasurementPresentation.horizontalDistance(validRangeM.lowerBound, as: unit)
        let maxDisplay = MeasurementPresentation.horizontalDistance(validRangeM.upperBound, as: unit)
        let inwardMin = ceil(minDisplay * 100 - 1e-9) / 100
        let inwardMax = floor(maxDisplay * 100 + 1e-9) / 100
        return (
            EncoderLoadInput.formatDisplayValue(inwardMin, locale: locale),
            EncoderLoadInput.formatDisplayValue(inwardMax, locale: locale)
        )
    }
}

public enum HorizontalManualDistanceFieldState: Equatable, Sendable {
    case blank
    case invalid
    case outOfRange
    case valid(Double)
}

/// Pure text-field parser for direct manual horizontal distance.
public enum HorizontalManualDistanceInput {
    public static func state(
        text: String,
        unit: HorizontalDistanceUnit,
        locale: Locale
    ) -> HorizontalManualDistanceFieldState {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .blank }
        guard let display = EncoderLoadInput.parseDisplayValue(trimmed, locale: locale) else {
            return .invalid
        }
        let meters = MeasurementPresentation.meters(display, from: unit)
        guard meters.isFinite else { return .invalid }
        return HorizontalManualDistance.isValid(meters) ? .valid(meters) : .outOfRange
    }

    public static func parseMeters(
        text: String,
        unit: HorizontalDistanceUnit,
        locale: Locale
    ) -> Double? {
        guard case .valid(let meters) = state(text: text, unit: unit, locale: locale) else {
            return nil
        }
        return meters
    }

    /// Rebase a valid field when the display unit changes. Three-decimal
    /// inward-clamped output keeps the rebased value valid; invalid text is
    /// left for the user to fix.
    public static func rebasedText(
        _ text: String,
        from oldUnit: HorizontalDistanceUnit,
        to newUnit: HorizontalDistanceUnit,
        locale: Locale
    ) -> String {
        guard oldUnit != newUnit,
              let meters = parseMeters(text: text, unit: oldUnit, locale: locale) else {
            return text
        }
        return HorizontalManualDistance.formatRebasedMeters(meters, unit: newUnit, locale: locale)
    }
}
