import Foundation

/// Pure input logic for the Encoder load field.
///
/// The visible text is a draft expressed in the mass unit that was active when
/// the user typed it. A valid canonical kilogram anchor is kept separately so
/// repeated kg/lb switches never compound display rounding. This mirrors the
/// Android `EncoderLoadDrafts`/`UnitAwareNumericInputState` contract without
/// depending on UIKit or SwiftUI.
public enum EncoderLoadInput {
    /// User-entered load range. The stepper and parser share it so the UI
    /// cannot enable a value the store will reject. Persistence also accepts
    /// finite non-negative legacy values above this bound for compatibility.
    public static let validRangeKg: ClosedRange<Double> = 0.0...1_000.0

    /// Parses a non-negative decimal in the user's locale and returns canonical kg.
    /// The locale separator is always accepted; the other common decimal mark
    /// is accepted unless it looks like a thousands separator (exactly three
    /// digits follow). Exponents, signs, multiple separators and whitespace
    /// inside the number are rejected instead of being reinterpreted.
    public static func parseKilograms(
        _ text: String,
        massUnit: MassUnit,
        locale: Locale
    ) -> Double? {
        guard let display = parseDisplayValue(text, locale: locale) else { return nil }
        let kilograms = MeasurementPresentation.kilograms(display, from: massUnit)
        guard kilograms.isFinite, validRangeKg.contains(kilograms) else { return nil }
        return kilograms
    }

    /// Result-edit variant: if the text still denotes the stored display value,
    /// return the exact stored kilogram anchor instead of re-parsing a rounded
    /// display string. This prevents notes-only edits from drifting the load.
    public static func parseKilograms(
        _ text: String,
        massUnit: MassUnit,
        locale: Locale,
        unchangedCanonicalKg: Double?
    ) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let unchangedCanonicalKg,
           trimmed == formatKilograms(unchangedCanonicalKg, massUnit: massUnit, locale: locale) {
            return unchangedCanonicalKg
        }
        return parseKilograms(text, massUnit: massUnit, locale: locale)
    }

    public static func parseDisplayValue(_ text: String, locale: Locale) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }

        var normalized = ""
        var separatorCount = 0
        var digitCount = 0
        var separatorCharacter: Character?
        for character in trimmed {
            if character >= "0", character <= "9" {
                normalized.append(character)
                digitCount += 1
            } else if character == "." || character == "," {
                separatorCount += 1
                guard separatorCount == 1 else { return nil }
                separatorCharacter = character
                normalized.append(".")
            } else {
                return nil
            }
        }
        guard digitCount > 0, !normalized.hasSuffix(".") else { return nil }
        let localeSeparator = locale.decimalSeparator?.first ?? "."
        if separatorCount == 1, let separatorCharacter, separatorCharacter != localeSeparator,
           let fraction = normalized.split(separator: ".").last,
           fraction.count == 3 {
            // E.g. "1,000" in en_US or "1.000" in es_ES: reject an ambiguous
            // grouping-looking alternate separator instead of returning 1.0.
            return nil
        }
        if normalized.hasPrefix(".") { normalized.insert("0", at: normalized.startIndex) }
        guard let value = Double(normalized), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Formats canonical kg in the requested mass unit, with at most two decimals
    /// and no grouping separators (loads are numeric input, not prose).
    public static func formatKilograms(
        _ kilograms: Double,
        massUnit: MassUnit,
        locale: Locale
    ) -> String {
        let display = MeasurementPresentation.mass(kilograms, as: massUnit)
        return formatDisplayValue(display, locale: locale)
    }

    public static func formatDisplayValue(_ value: Double, locale: Locale) -> String {
        let safe = value.isFinite ? (value == 0.0 ? 0.0 : value) : 0.0
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        if let formatted = formatter.string(from: NSNumber(value: safe)), !formatted.isEmpty {
            return formatted
        }
        var fallback = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), safe)
        if fallback.contains(".") {
            while fallback.hasSuffix("0") { fallback.removeLast() }
            if fallback.hasSuffix(".") { fallback.removeLast() }
        }
        return fallback.isEmpty ? "0" : fallback
    }
}

public struct EncoderLoadDraft: Equatable, Sendable {
    public let text: String
    public let massUnit: MassUnit
    public let requiresReview: Bool
    public let canonicalAnchorKg: Double?
    public let lastValidKg: Double

    init(
        text: String,
        massUnit: MassUnit,
        requiresReview: Bool,
        canonicalAnchorKg: Double?,
        lastValidKg: Double
    ) {
        self.text = text
        self.massUnit = massUnit
        self.requiresReview = requiresReview
        self.canonicalAnchorKg = canonicalAnchorKg
        self.lastValidKg = lastValidKg
    }
}

/// One independent draft per Encoder exercise.
public struct EncoderLoadDrafts: Equatable, Sendable {
    public private(set) var inputs: [EncoderExercise: EncoderLoadDraft]

    public init(defaultsKg: [EncoderExercise: Double], units: UnitProfile, locale: Locale) {
        var initial: [EncoderExercise: EncoderLoadDraft] = [:]
        for exercise in EncoderExercise.allCases {
            let requested = defaultsKg[exercise] ?? 0
            let kilograms = requested.isFinite
                ? min(max(requested, EncoderLoadInput.validRangeKg.lowerBound),
                      EncoderLoadInput.validRangeKg.upperBound)
                : 0
            initial[exercise] = Self.resolved(
                kilograms: kilograms,
                massUnit: units.mass,
                locale: locale
            )
        }
        self.inputs = initial
    }

    public func input(_ exercise: EncoderExercise) -> EncoderLoadDraft {
        if let existing = inputs[exercise] { return existing }
        return Self.resolved(kilograms: 0, massUnit: .kilograms, locale: Locale(identifier: "en_US_POSIX"))
    }

    public func text(_ exercise: EncoderExercise) -> String { input(exercise).text }

    /// Stores a temporary edit. It does not overwrite `lastValidKg`; commit or
    /// navigation actions validate/normalize it.
    public mutating func edit(_ exercise: EncoderExercise, text: String, units: UnitProfile) {
        let previous = input(exercise)
        inputs[exercise] = EncoderLoadDraft(
            text: text,
            massUnit: units.mass,
            requiresReview: false,
            canonicalAnchorKg: nil,
            lastValidKg: previous.lastValidKg
        )
    }

    /// Confirms on blur. Blank input reverts to the last valid value. A valid
    /// number is normalized and becomes the new anchor. Invalid text remains
    /// visible and blocks analysis until edited (it is never silently saved as 0).
    public mutating func commit(
        _ exercise: EncoderExercise,
        units: UnitProfile,
        locale: Locale
    ) {
        var draft = input(exercise)
        if draft.massUnit != units.mass {
            rebase(to: units, locale: locale)
            draft = input(exercise)
        }
        if draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            inputs[exercise] = Self.resolved(
                kilograms: draft.lastValidKg,
                massUnit: units.mass,
                locale: locale
            )
            return
        }
        if let parsed = EncoderLoadInput.parseKilograms(
            draft.text,
            massUnit: draft.massUnit,
            locale: locale
        ) {
            let canonical = Self.anchoredValue(for: draft, parsed: parsed, locale: locale)
            inputs[exercise] = Self.resolved(
                kilograms: canonical,
                massUnit: units.mass,
                locale: locale
            )
        } else {
            inputs[exercise] = EncoderLoadDraft(
                text: draft.text,
                massUnit: units.mass,
                requiresReview: true,
                canonicalAnchorKg: nil,
                lastValidKg: draft.lastValidKg
            )
        }
    }

    /// Re-expresses every draft in the new unit without rounding drift. Invalid
    /// text is retained and latched for review instead of being reinterpreted.
    public mutating func rebase(to units: UnitProfile, locale: Locale) {
        var updated: [EncoderExercise: EncoderLoadDraft] = [:]
        for exercise in EncoderExercise.allCases {
            let draft = input(exercise)
            if draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                updated[exercise] = Self.resolved(
                    kilograms: draft.lastValidKg,
                    massUnit: units.mass,
                    locale: locale
                )
                continue
            }
            if draft.requiresReview {
                updated[exercise] = EncoderLoadDraft(
                    text: draft.text,
                    massUnit: units.mass,
                    requiresReview: true,
                    canonicalAnchorKg: nil,
                    lastValidKg: draft.lastValidKg
                )
                continue
            }
            if let parsed = EncoderLoadInput.parseKilograms(
                draft.text,
                massUnit: draft.massUnit,
                locale: locale
            ) {
                let canonical = Self.anchoredValue(for: draft, parsed: parsed, locale: locale)
                updated[exercise] = Self.resolved(
                    kilograms: canonical,
                    massUnit: units.mass,
                    locale: locale
                )
            } else {
                updated[exercise] = EncoderLoadDraft(
                    text: draft.text,
                    massUnit: units.mass,
                    requiresReview: true,
                    canonicalAnchorKg: nil,
                    lastValidKg: draft.lastValidKg
                )
            }
        }
        inputs = updated
    }

    /// Returns canonical kg only when the current text is valid in the current
    /// profile. A pending invalid edit or unit-mismatch returns `nil`.
    public func canonicalKg(
        _ exercise: EncoderExercise,
        units: UnitProfile,
        locale: Locale
    ) -> Double? {
        let draft = input(exercise)
        guard draft.massUnit == units.mass, !draft.requiresReview else { return nil }
        let trimmed = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let parsed = EncoderLoadInput.parseKilograms(
            trimmed,
            massUnit: draft.massUnit,
            locale: locale
        ) else { return nil }
        return Self.anchoredValue(for: draft, parsed: parsed, locale: locale)
    }

    public func isValid(
        _ exercise: EncoderExercise,
        units: UnitProfile,
        locale: Locale
    ) -> Bool {
        canonicalKg(exercise, units: units, locale: locale) != nil
    }

    public func hasInvalidCurrentValue(
        _ exercise: EncoderExercise,
        units: UnitProfile,
        locale: Locale
    ) -> Bool {
        let draft = input(exercise)
        guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return canonicalKg(exercise, units: units, locale: locale) == nil
    }

    public func lastValidKg(_ exercise: EncoderExercise) -> Double {
        input(exercise).lastValidKg
    }

    public mutating func setCanonicalKg(
        _ kilograms: Double,
        for exercise: EncoderExercise,
        units: UnitProfile,
        locale: Locale
    ) {
        guard kilograms.isFinite, EncoderLoadInput.validRangeKg.contains(kilograms) else { return }
        inputs[exercise] = Self.resolved(
            kilograms: kilograms,
            massUnit: units.mass,
            locale: locale
        )
    }

    /// Applies a stepper delta expressed in the current display unit through
    /// the canonical kilogram anchor, then clamps to the documented range.
    public mutating func adjust(
        _ exercise: EncoderExercise,
        displayDelta: Double,
        units: UnitProfile,
        locale: Locale
    ) {
        guard displayDelta.isFinite else { return }
        let current = canonicalKg(exercise, units: units, locale: locale)
            ?? input(exercise).lastValidKg
        let deltaKg = MeasurementPresentation.kilograms(displayDelta, from: units.mass)
        let next = min(max(current + deltaKg, EncoderLoadInput.validRangeKg.lowerBound),
                       EncoderLoadInput.validRangeKg.upperBound)
        inputs[exercise] = Self.resolved(
            kilograms: next,
            massUnit: units.mass,
            locale: locale
        )
    }

    private static func anchoredValue(
        for draft: EncoderLoadDraft,
        parsed: Double,
        locale: Locale
    ) -> Double {
        if let anchor = draft.canonicalAnchorKg,
           let display = EncoderLoadInput.parseDisplayValue(draft.text, locale: locale),
           abs(display - MeasurementPresentation.mass(anchor, as: draft.massUnit)) <= 0.0050001 {
            return anchor
        }
        return parsed
    }

    private static func resolved(
        kilograms: Double,
        massUnit: MassUnit,
        locale: Locale
    ) -> EncoderLoadDraft {
        let safe: Double
        if kilograms.isFinite {
            safe = min(max(kilograms, EncoderLoadInput.validRangeKg.lowerBound),
                       EncoderLoadInput.validRangeKg.upperBound)
        } else {
            safe = 0
        }
        return EncoderLoadDraft(
            text: EncoderLoadInput.formatKilograms(safe, massUnit: massUnit, locale: locale),
            massUnit: massUnit,
            requiresReview: false,
            canonicalAnchorKg: safe,
            lastValidKg: safe
        )
    }
}
