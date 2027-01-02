import Foundation

/// Pure text/state helpers for Angle Studio VoiceOver readouts, custom rotor
/// labels and edge-snap announcements. Presentation strings are localized by
/// the app and passed in as templates.
public enum AngleVoiceOver {
    /// Formatted degree value with unit, rounded to at most one decimal.
    public static func degreeText(_ degrees: Double, locale: Locale) -> String {
        guard degrees.isFinite else { return "—" }
        return degrees.formatted(
            .number.precision(.fractionLength(0...1)).locale(locale)
        ) + "°"
    }

    /// Angle name with an optional localized clinical qualifier (e.g.
    /// “Knee extension, Hyperextension”), used as the spoken subject of a snap
    /// announcement so the degree is not repeated.
    public static func angleName(name: String, qualifier: String? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "—" : trimmed
        guard let qualifier = qualifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !qualifier.isEmpty else { return title }
        return "\(title), \(qualifier)"
    }

    /// Rotor/row/readout label combining name, reading and optional qualifier.
    public static func angleLabel(
        name: String,
        degrees: Double?,
        qualifier: String? = nil,
        locale: Locale
    ) -> String {
        let subject = angleName(name: name, qualifier: qualifier)
        guard let degrees, degrees.isFinite else { return subject }
        return "\(subject), \(degreeText(degrees, locale: locale))"
    }

    /// Localized "snapped" announcement: `<name[, qualifier]> <template>` with
    /// the degree inserted once. Callers pass the clinical display degrees
    /// (not the raw geometric interior angle) so supplementary/signed presets
    /// announce the same reading shown in the UI.
    public static func snapAnnouncement(
        template: String,
        angleName: String,
        displayDegrees: Double,
        qualifierText: String? = nil,
        locale: Locale
    ) -> String {
        let subject = Self.angleName(name: angleName, qualifier: qualifierText)
        return String(format: template, subject, degreeText(displayDegrees, locale: locale))
    }

    /// Announces once when a drag enters the snapped state; leaving the edge
    /// (or ending the gesture/confirmation) re-arms the next snap.
    public static func shouldAnnounceSnap(isSnapped: Bool, alreadyAnnounced: Bool) -> Bool {
        isSnapped && !alreadyAnnounced
    }

    /// Reading announced when the snapping toggle changes.
    public static func snapToggleText(
        enabled: Bool,
        onTemplate: String,
        offTemplate: String
    ) -> String {
        enabled ? onTemplate : offTemplate
    }
}
