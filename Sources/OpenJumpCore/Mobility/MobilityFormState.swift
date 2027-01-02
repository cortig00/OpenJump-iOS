import Foundation

/// Side of a bilateral mobility reading.
public enum MobilitySide: String, CaseIterable, Equatable, Hashable, Sendable {
    case left = "LEFT"
    case right = "RIGHT"
}

/// State of one mobility text field: unmeasured, usable number, or
/// non-blank text that is not a usable number.
public enum MobilityFieldState: Equatable, Sendable {
    case blank
    case valid(Double)
    case invalid
}

/// Identifies one side of one test (omission keys, invalid-field lists).
public struct MobilitySideKey: Hashable, Equatable, Sendable {
    public let test: MobilityTest
    public let side: MobilitySide

    public init(test: MobilityTest, side: MobilitySide) {
        self.test = test
        self.side = side
    }
}

/// Pure form helpers for the mobility screen. Faithful port of the
/// Android `MobilityUiState.kt` helpers: omission always wins over
/// typed text, blank is never zero, and no side is ever imputed.
public enum MobilityFormState {
    public static func fieldState(text: String, test: MobilityTest, locale: Locale) -> MobilityFieldState {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .blank
        }
        if let value = parseMobilityInput(text: text, test: test, locale: locale) {
            return .valid(value)
        }
        return .invalid
    }

    public static func sideTag(test: MobilityTest, side: MobilitySide) -> String {
        "\(test.rawValue):\(side.rawValue)"
    }

    /// Serializes omitted sides in protocol order (stable, savable).
    public static func encodeSideTags(_ omitted: Set<MobilitySideKey>) -> String {
        var tags: [String] = []
        for test in MobilityTest.allCases {
            for side in MobilitySide.allCases
            where omitted.contains(MobilitySideKey(test: test, side: side)) {
                tags.append(sideTag(test: test, side: side))
            }
        }
        return tags.joined(separator: ",")
    }

    /// Parses side tags; unknown or malformed tags are ignored.
    public static func parseSideTags(_ tags: String) -> Set<MobilitySideKey> {
        var parsed = Set<MobilitySideKey>()
        for tag in tags.split(separator: ",") {
            if tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let test = MobilityTest(rawValue: String(parts[0])),
                  let side = MobilitySide(rawValue: String(parts[1])) else { continue }
            parsed.insert(MobilitySideKey(test: test, side: side))
        }
        return parsed
    }

    /// Non-blank but unparseable sides of included tests, in protocol
    /// order. Explicitly omitted sides are never invalid.
    public static func invalidFields(
        included: [MobilityTest],
        inputs: [MobilityTest: (left: String, right: String)],
        locale: Locale,
        omitted: Set<MobilitySideKey> = []
    ) -> [MobilitySideKey] {
        var invalid: [MobilitySideKey] = []
        for test in MobilityTest.allCases where included.contains(test) {
            let pair = inputs[test] ?? (left: "", right: "")
            if !omitted.contains(MobilitySideKey(test: test, side: .left)),
               case .invalid = fieldState(text: pair.left, test: test, locale: locale) {
                invalid.append(MobilitySideKey(test: test, side: .left))
            }
            if !omitted.contains(MobilitySideKey(test: test, side: .right)),
               case .invalid = fieldState(text: pair.right, test: test, locale: locale) {
                invalid.append(MobilitySideKey(test: test, side: .right))
            }
        }
        return invalid
    }

    /// Rows that would be saved, in protocol order. Blank, invalid and
    /// omitted sides all become nil — never imputed from the other side.
    public static func readings(
        included: [MobilityTest],
        inputs: [MobilityTest: (left: String, right: String)],
        locale: Locale,
        omitted: Set<MobilitySideKey> = []
    ) -> [MobilityReading] {
        MobilityTest.allCases.filter { included.contains($0) }.map { test in
            let pair = inputs[test] ?? (left: "", right: "")
            return MobilityReading(
                test: test,
                left: sideValue(pair.left, test: test, locale: locale,
                                omitted: omitted.contains(MobilitySideKey(test: test, side: .left))),
                right: sideValue(pair.right, test: test, locale: locale,
                                 omitted: omitted.contains(MobilitySideKey(test: test, side: .right)))
            )
        }
    }

    private static func sideValue(
        _ text: String,
        test: MobilityTest,
        locale: Locale,
        omitted: Bool
    ) -> Double? {
        guard !omitted else { return nil }
        if case .valid(let value) = fieldState(text: text, test: test, locale: locale) {
            return value
        }
        return nil
    }

    /// Save guard: non-empty routine, no invalid fields, at least one
    /// measured side — the same condition the store validation enforces.
    public static func canSave(
        included: [MobilityTest],
        inputs: [MobilityTest: (left: String, right: String)],
        locale: Locale,
        omitted: Set<MobilitySideKey> = []
    ) -> Bool {
        !included.isEmpty
            && invalidFields(included: included, inputs: inputs, locale: locale, omitted: omitted).isEmpty
            && readings(included: included, inputs: inputs, locale: locale, omitted: omitted)
                .contains { $0.left != nil || $0.right != nil }
    }

    /// Current minus previous for one test/side, only when both sides
    /// were really measured; nil otherwise (never imputed).
    public static func delta(
        current: [MobilityReading],
        previous: [MobilityReading],
        test: MobilityTest,
        side: MobilitySide
    ) -> Double? {
        guard let currentValue = value(in: current, test: test, side: side),
              let previousValue = value(in: previous, test: test, side: side) else {
            return nil
        }
        return currentValue - previousValue
    }

    public static func delta(current: Double?, previous: Double?) -> Double? {
        guard let current, let previous else { return nil }
        return current - previous
    }

    private static func value(
        in readings: [MobilityReading],
        test: MobilityTest,
        side: MobilitySide
    ) -> Double? {
        guard let reading = readings.first(where: { $0.test == test }) else { return nil }
        return side == .left ? reading.left : reading.right
    }

    /// Most recent strictly-older evaluation (same owner/version) that
    /// actually measured `test`/`side`, as a comparison point. Routine
    /// equality is NOT required: a side is compared only when measured.
    public static func previousSideValue(
        current: MobilityEvaluation,
        history: [MobilityEvaluation],
        test: MobilityTest,
        side: MobilitySide
    ) -> MobilitySidePoint? {
        var best: MobilitySidePoint?
        for candidate in history {
            guard candidate.id != current.id,
                  candidate.owner == current.owner,
                  candidate.protocolVersion == current.protocolVersion,
                  isOlderThan(candidate, current),
                  let reading = candidate.readings.first(where: { $0.test == test }),
                  let value = side == .left ? reading.left : reading.right else { continue }
            let point = MobilitySidePoint(evaluationId: candidate.id, createdAt: candidate.createdAt, value: value)
            if let incumbent = best {
                if candidate.createdAt > incumbent.createdAt
                    || (candidate.createdAt == incumbent.createdAt && candidate.id > incumbent.evaluationId) {
                    best = point
                }
            } else {
                best = point
            }
        }
        return best
    }

    /// Per-test/per-side comparisons of `current` in its routine order.
    public static func sideComparisons(
        current: MobilityEvaluation,
        history: [MobilityEvaluation]
    ) -> [MobilitySideComparison] {
        current.readings.flatMap { reading in
            MobilitySide.allCases.map { side in
                MobilitySideComparison(
                    test: reading.test,
                    side: side,
                    current: side == .left ? reading.left : reading.right,
                    previous: previousSideValue(current: current, history: history, test: reading.test, side: side)
                )
            }
        }
    }

    private static func isOlderThan(_ lhs: MobilityEvaluation, _ rhs: MobilityEvaluation) -> Bool {
        lhs.createdAt < rhs.createdAt || (lhs.createdAt == rhs.createdAt && lhs.id < rhs.id)
    }

    // MARK: - Display formatting (Kotlin parity)

    /// Fixed display decimals: ankle tape two decimals, goniometry whole.
    public static func displayDecimals(for test: MobilityTest) -> Int {
        test == .ankleLunge ? 2 : 0
    }

    /// Space before cm units, none before the degree sign.
    public static func unitSuffix(test: MobilityTest, unit: String) -> String {
        test == .ankleLunge ? " \(unit)" : unit
    }

    /// Measured value with exactly `decimals` digits, half-up rounding
    /// and the locale decimal separator, no grouping. A zero rounded
    /// result is canonical `0`/`0.0`, never `-0`.
    public static func formatValue(_ value: Double, locale: Locale, decimals: Int) -> String {
        guard value.isFinite else { return "\(value)" }
        let fractionDigits = max(decimals, 0)
        let rounded = roundedDecimal(value, fractionDigits: fractionDigits)
        return formatDecimal(rounded, locale: locale, fractionDigits: fractionDigits)
    }

    /// Signed difference formatted like `formatValue`, rounded before the
    /// sign is decided (a delta rounding to zero shows no sign).
    public static func formatDifference(current: Double, previous: Double, locale: Locale, decimals: Int) -> String {
        let fractionDigits = max(decimals, 0)
        guard current.isFinite, previous.isFinite else {
            return formatValue(current - previous, locale: locale, decimals: fractionDigits)
        }
        let delta = decimalDifference(current: current, previous: previous, fractionDigits: fractionDigits)
        let sign: String
        if delta > 0 { sign = "+" } else if delta < 0 { sign = "-" } else { sign = "" }
        let magnitudeText = formatDecimal(abs(delta), locale: locale, fractionDigits: fractionDigits)
        return sign + magnitudeText
    }
}

// MARK: - Decimal formatting helpers (exact half-up via Decimal)

private func roundedDecimal(_ value: Double, fractionDigits: Int) -> Decimal {
    var decimal = Decimal(value)
    var result = Decimal()
    NSDecimalRound(&result, &decimal, fractionDigits, .plain)
    return result == 0 ? Decimal(0) : result
}

private func decimalDifference(current: Double, previous: Double, fractionDigits: Int) -> Decimal {
    var difference = Decimal(current) - Decimal(previous)
    var rounded = Decimal()
    NSDecimalRound(&rounded, &difference, fractionDigits, .plain)
    return rounded == 0 ? Decimal(0) : rounded
}

private func formatDecimal(_ decimal: Decimal, locale: Locale, fractionDigits: Int) -> String {
    let formatter = NumberFormatter()
    formatter.locale = locale
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = fractionDigits
    formatter.maximumFractionDigits = fractionDigits
    formatter.usesGroupingSeparator = false
    formatter.roundingMode = .halfUp
    return formatter.string(from: NSDecimalNumber(decimal: decimal)) ?? "\(decimal)"
}


/// Comparison point for one measured side (Kotlin `MobilitySidePoint`).
public struct MobilitySidePoint: Equatable, Sendable {
    public let evaluationId: String
    public let createdAt: Int64
    public let value: Double

    public init(evaluationId: String, createdAt: Int64, value: Double) {
        self.evaluationId = evaluationId
        self.createdAt = createdAt
        self.value = value
    }
}

/// Current vs previous for one test/side (Kotlin `MobilitySideComparison`).
public struct MobilitySideComparison: Equatable, Sendable {
    public let test: MobilityTest
    public let side: MobilitySide
    public let current: Double?
    public let previous: MobilitySidePoint?

    public init(test: MobilityTest, side: MobilitySide, current: Double?, previous: MobilitySidePoint?) {
        self.test = test
        self.side = side
        self.current = current
        self.previous = previous
    }
}
