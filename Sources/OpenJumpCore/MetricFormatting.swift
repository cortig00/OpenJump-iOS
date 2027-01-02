import Foundation

/// Presentation only. Keep full precision in calculations, storage and data exports.
public struct FormattedMetricParts: Equatable, Sendable {
    public let valueString: String
    public let unitString: String
    public var combined: String { unitString.isEmpty ? valueString : "\(valueString) \(unitString)" }
}

/// Format a known value already converted to its display unit.
public func formattedMetricParts(value: Double, unit: String, locale: Locale) -> FormattedMetricParts {
    let digits: ClosedRange<Int>
    switch unit {
    case "cm": digits = 2...2
    case "in", "%": digits = 0...1
    case "ms", "N", "W", "N·s/m": digits = 0...0
    case "m/s", "ft/s": digits = 0...2
    case "": digits = 3...3 // FVP coefficient of determination (R²)
    default: digits = 0...3
    }
    var number = value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    // Some locales (including es_ES) group only from five digits. Keep
    // four-digit whole measurements grouped using the locale's separator.
    if digits.upperBound == 0, let separator = locale.groupingSeparator,
       !number.contains(separator), number.filter(\.isNumber).count == 4 {
        number.insert(contentsOf: separator, at: number.index(number.endIndex, offsetBy: -3))
    }
    return FormattedMetricParts(valueString: number, unitString: unit)
}

public func formattedShortLength(_ centimeters: Double, unit: ShortLengthUnit, locale: Locale) -> FormattedMetricParts {
    let value = MeasurementPresentation.shortLength(centimeters, as: unit)
    return formattedMetricParts(value: value, unit: unit.rawValue, locale: locale)
}

public func formattedEncoderDisplacement(_ meters: Double, unit: EncoderDisplacementUnit, locale: Locale) -> FormattedMetricParts {
    let value = MeasurementPresentation.encoderDisplacement(meters, as: unit)
    let digits: ClosedRange<Int>
    switch unit {
    case .meters: digits = 2...2
    case .centimeters: digits = 0...1
    case .millimeters: digits = 0...0
    case .inches: digits = 0...1
    }
    let number = value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    return FormattedMetricParts(valueString: number, unitString: unit.rawValue)
}

/// Converts/validates a known primary metric to its display unit using the
/// same rules as `formattedMetricParts`; returns nil for unknown/mismatched
/// metrics (which are then displayed unchanged).
private func convertedMetricForDisplay(
    key: String, unit: String, value: Double, units: UnitProfile
) -> (key: String, value: Double, unit: String)? {
    let expected: [String: Set<String>] = [
        "HEIGHT_CM": ["CENTIMETER", "cm"], "JUMP_HEIGHT": ["CENTIMETER", "cm"],
        "DISTANCE_CM": ["CENTIMETER", "cm"], "DISTANCE_M": ["METER", "m"],
        "MEAN_HORIZONTAL_VELOCITY_MPS": ["METER_PER_SECOND", "m/s"],
        "TAKEOFF_VELOCITY_MPS": ["METER_PER_SECOND", "m/s"],
        "RSI_MOD": ["METER_PER_SECOND", "m/s"], "RSI": ["METER_PER_SECOND", "m/s"],
        "BEST_FIVE_RSI_MEAN": ["METER_PER_SECOND", "m/s"],
        "FLIGHT_TIME_MS": ["MILLISECOND", "ms"], "TIME_TO_TAKEOFF_MS": ["MILLISECOND", "ms"],
        "CONTACT_TIME_MS": ["MILLISECOND", "ms"], "ASYMMETRY_PERCENT": ["PERCENT", "%"],
        "RELATIVE_JUMP_HEIGHT_PERCENT": ["PERCENT", "%"], "RELATIVE_HORIZONTAL_DISTANCE_PERCENT": ["PERCENT", "%"],
        "ESTIMATED_PEAK_POWER_SAYERS_W": ["WATT", "W"], "SAYERS_POWER_W": ["WATT", "W"], "POWER": ["WATT", "W"],
        "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG": ["WATT_PER_KILOGRAM", "W/kg"],
        "ESTIMATED_POTENTIAL_ENERGY_J": ["JOULE", "J"], "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J": ["JOULE", "J"],
        "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS": ["KILOGRAM_METER_PER_SECOND", "kg·m/s"]
    ]
    let upper = key.uppercased()
    guard let accepted = expected[upper], accepted.contains(unit) else { return nil }
    var converted = value
    var displayUnit = unit
    switch upper {
    case "HEIGHT_CM", "JUMP_HEIGHT":
        converted = MeasurementPresentation.shortLength(value, as: units.shortLength)
        displayUnit = units.shortLength.rawValue
    case "DISTANCE_CM":
        converted = MeasurementPresentation.horizontalDistance(value / 100, as: units.horizontalDistance)
        displayUnit = units.horizontalDistance.rawValue
    case "DISTANCE_M":
        converted = MeasurementPresentation.horizontalDistance(value, as: units.horizontalDistance)
        displayUnit = units.horizontalDistance.rawValue
    case "TAKEOFF_VELOCITY_MPS", "MEAN_HORIZONTAL_VELOCITY_MPS", "RSI_MOD", "RSI", "BEST_FIVE_RSI_MEAN":
        converted = MeasurementPresentation.speed(value, as: units.speed)
        displayUnit = units.speed == .metersPerSecond ? "m/s" : "ft/s"
    case "FLIGHT_TIME_MS", "TIME_TO_TAKEOFF_MS", "CONTACT_TIME_MS":
        converted = MeasurementPresentation.timing(value, as: units.timing)
        displayUnit = units.timing.rawValue
    case "ASYMMETRY_PERCENT", "RELATIVE_JUMP_HEIGHT_PERCENT", "RELATIVE_HORIZONTAL_DISTANCE_PERCENT":
        displayUnit = "%"
    case "ESTIMATED_PEAK_POWER_SAYERS_W", "SAYERS_POWER_W", "POWER":
        displayUnit = "W"
    case "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG":
        displayUnit = "W/kg"
    case "ESTIMATED_POTENTIAL_ENERGY_J", "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J":
        displayUnit = "J"
    case "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS":
        displayUnit = "kg·m/s"
    default:
        break
    }
    return (upper, converted, displayUnit)
}

/// Formats a positive improvement for a primary metric series so a real but
/// small gain (e.g. 0.1 cm converted to inches) never collapses to a "+0"
/// claim. Falls back to extra decimal/significant precision only when the
/// normal display formatting contains no non-zero digit; uses the same unit
/// conversion as `formattedMetric`.
public func formattedMetricDelta(
    _ delta: Double,
    key: String,
    unit: String,
    units: UnitProfile,
    locale: Locale
) -> String {
    guard delta.isFinite, let metric = try? SavedMetric(
        key: key, unit: unit, value: delta, ordinal: 0
    ) else {
        return "\(delta)"
    }
    let standard = formattedMetricParts(metric, units: units, locale: locale)
    let hasNonZeroDigit = standard.valueString.contains { "123456789".contains($0) }
    if hasNonZeroDigit { return standard.combined }
    guard let converted = convertedMetricForDisplay(
        key: key, unit: unit, value: delta, units: units
    ) else { return standard.combined }
    // Extra precision keeps a genuine positive improvement visible; fall back
    // to significant digits for sub-0.0001 display-unit gains.
    var precise = converted.value.formatted(
        .number.precision(.fractionLength(4...6)).locale(locale)
    )
    if !precise.contains(where: { "123456789".contains($0) }) {
        precise = converted.value.formatted(
            .number.precision(.significantDigits(2...3)).locale(locale)
        )
    }
    return converted.unit.isEmpty ? precise : "\(precise) \(converted.unit)"
}

public func formattedMetricParts(_ metric: SavedMetric, units: UnitProfile, locale: Locale) -> FormattedMetricParts {
    let key = metric.key.uppercased()
    if let converted = convertedMetricForDisplay(
        key: key, unit: metric.unit, value: metric.value, units: units
    ) {
        return formattedMetricParts(value: converted.value, unit: converted.unit, locale: locale)
    }
    return FormattedMetricParts(
        valueString: metric.value.formatted(.number.precision(.fractionLength(0...3)).locale(locale)),
        unitString: metric.unit
    )
}

public func formattedMetric(_ metric: SavedMetric, units: UnitProfile, locale: Locale) -> String {
    formattedMetricParts(metric, units: units, locale: locale).combined
}
