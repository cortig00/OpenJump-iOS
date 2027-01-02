import Foundation

public enum ThemeMode: String, CaseIterable, Sendable { case system, light, dark }

public enum AppLanguage: String, CaseIterable, Sendable {
    case system, es, es419 = "es-419", en, fr, de, ptBR = "pt-BR", ptPT = "pt-PT", it, tr
    case pl, ja, ko, hi, zhHans = "zh-Hans"
    public var localeIdentifier: String? { self == .system ? nil : rawValue }
}

public enum ShortLengthUnit: String, CaseIterable, Sendable { case cm, inches = "in" }
public enum HorizontalDistanceUnit: String, CaseIterable, Sendable { case meters = "m", feet = "ft" }
public enum EncoderDisplacementUnit: String, CaseIterable, Sendable {
    case meters = "m", millimeters = "mm", centimeters = "cm", inches = "in"
}
public enum MassUnit: String, CaseIterable, Sendable { case kilograms = "kg", pounds = "lb" }
public enum SpeedUnit: String, CaseIterable, Sendable { case metersPerSecond = "mps", feetPerSecond = "ftps" }
public enum TimingUnit: String, CaseIterable, Sendable { case milliseconds = "ms", seconds = "s" }

public struct UnitProfile: Equatable, Sendable {
    public var shortLength: ShortLengthUnit = .cm
    public var horizontalDistance: HorizontalDistanceUnit = .meters
    public var encoderDisplacement: EncoderDisplacementUnit = .centimeters
    public var mass: MassUnit = .kilograms
    public var speed: SpeedUnit = .metersPerSecond
    public var timing: TimingUnit = .milliseconds

    public init(
        shortLength: ShortLengthUnit = .cm,
        horizontalDistance: HorizontalDistanceUnit = .meters,
        encoderDisplacement: EncoderDisplacementUnit = .centimeters,
        mass: MassUnit = .kilograms,
        speed: SpeedUnit = .metersPerSecond,
        timing: TimingUnit = .milliseconds
    ) {
        self.shortLength = shortLength
        self.horizontalDistance = horizontalDistance
        self.encoderDisplacement = encoderDisplacement
        self.mass = mass
        self.speed = speed
        self.timing = timing
    }

    public static let metric = UnitProfile()
    public static let unitedStates = UnitProfile(
        shortLength: .inches,
        horizontalDistance: .feet,
        encoderDisplacement: .inches,
        mass: .pounds,
        speed: .feetPerSecond
    )
    public var preset: UnitPreset {
        self == .metric ? .metric : (self == .unitedStates ? .unitedStates : .custom)
    }
}

public enum UnitPreset: Sendable { case metric, unitedStates, custom }

public enum MeasurementPresentation {
    public static func shortLength(_ centimeters: Double, as unit: ShortLengthUnit) -> Double {
        unit == .cm ? centimeters : centimeters / 2.54
    }
    public static func centimeters(_ value: Double, from unit: ShortLengthUnit) -> Double {
        unit == .cm ? value : value * 2.54
    }
    public static func horizontalDistance(_ meters: Double, as unit: HorizontalDistanceUnit) -> Double {
        unit == .meters ? meters : meters / 0.3048
    }
    public static func encoderDisplacement(_ meters: Double, as unit: EncoderDisplacementUnit) -> Double {
        switch unit {
        case .meters: return meters
        case .millimeters: return meters * 1000
        case .centimeters: return meters * 100
        case .inches: return meters / 0.0254
        }
    }
    public static func meters(_ value: Double, from unit: HorizontalDistanceUnit) -> Double {
        unit == .meters ? value : value * 0.3048
    }
    public static func mass(_ kilograms: Double, as unit: MassUnit) -> Double {
        unit == .kilograms ? kilograms : kilograms / 0.45359237
    }
    public static func kilograms(_ value: Double, from unit: MassUnit) -> Double {
        unit == .kilograms ? value : value * 0.45359237
    }
    public static func speed(_ metersPerSecond: Double, as unit: SpeedUnit) -> Double {
        unit == .metersPerSecond ? metersPerSecond : metersPerSecond / 0.3048
    }
    public static func metersPerSecond(_ value: Double, from unit: SpeedUnit) -> Double {
        unit == .metersPerSecond ? value : value * 0.3048
    }
    public static func timing(_ milliseconds: Double, as unit: TimingUnit) -> Double {
        unit == .milliseconds ? milliseconds : milliseconds / 1000
    }
    public static func milliseconds(_ value: Double, from unit: TimingUnit) -> Double {
        unit == .milliseconds ? value : value * 1000
    }

    public static func parsePositive(_ text: String, locale: Locale) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        let separator = locale.decimalSeparator ?? "."
        var body = input
        if body.first == "+" { body.removeFirst() }
        guard !body.isEmpty else { return nil }
        let pieces = body.components(separatedBy: separator)
        guard pieces.count <= 2,
              pieces.allSatisfy({ $0.allSatisfy { $0 >= "0" && $0 <= "9" } }),
              !pieces[0].isEmpty,
              pieces.count == 1 || !pieces[1].isEmpty else { return nil }
        let normalized = pieces.joined(separator: ".")
        guard let decimal = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let decimalValue = NSDecimalNumber(decimal: decimal).doubleValue
        guard decimalValue.isFinite, decimalValue > 0 else { return nil }
        guard let result = Double(normalized), result.isFinite, result > 0 else { return nil }
        return result
    }
}
