import Foundation
import OpenJumpCore

/// Only explain measurements whose source timestamps reproduce the stored height.
struct JumpHeightCalculation {
    let height: SavedMetric
    let gravity: String
    let flightSeconds: String
    let timeDifference: String
    var numerator: String { "\(gravity) × \(flightSeconds)²" }

    // Linear equivalents for VoiceOver.
    var timeEquation: String { "t = \(timeDifference) = \(flightSeconds) s" }
    var heightEquation: String { "h = \(numerator) / 8" }
    let meters: String

    init?(events: [JumpEventMark], metrics: [SavedMetric], locale: Locale) {
        guard let takeoff = events.first(where: { $0.kind == .takeoff })?.ptsUs,
              let landing = events.first(where: { $0.kind == .landing })?.ptsUs,
              let flight = try? JumpMath.computeFlight(takeoffUs: takeoff, landingUs: landing),
              let height = metrics.first(where: { $0.key == "HEIGHT_CM" || $0.key == "JUMP_HEIGHT" }),
              ["CENTIMETER", "cm"].contains(height.unit),
              abs(height.value - flight.heightCm) < 1e-8 else { return nil }

        func number(_ value: Double) -> String {
            value.formatted(.number.grouping(.never).precision(.fractionLength(3...6)).locale(locale))
        }
        let start = number(JumpMath.usToSeconds(takeoff))
        let end = number(JumpMath.usToSeconds(landing))
        flightSeconds = number(flight.flightTimeS)
        self.height = height
        gravity = number(JumpMath.gravity)
        timeDifference = "\(end) s − \(start) s"
        meters = number(flight.heightM) + " m"
    }
}

#if os(iOS)
import SwiftUI

struct JumpHeightBreakdown: View {
    let calculation: JumpHeightCalculation
    let result: FormattedMetricParts
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        VStack(spacing: OpenJumpSpacing.md) {
            Divider()
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                parameter("t", key: "metric.FLIGHT_TIME_MS", value: calculation.flightSeconds + " s")
                Text(verbatim: jumpEventTitle(.landing, language: language) + " − " + jumpEventTitle(.takeoff, language: language))
                Text(verbatim: calculation.timeDifference)
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(theme.onSurfaceVariant)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppText.string("metric.FLIGHT_TIME_MS", language: language) + ", " + calculation.timeEquation)

            parameter("g", key: "jumps.height.gravity", value: calculation.gravity + " m/s²")

            VStack(spacing: OpenJumpSpacing.md) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        symbolicFormula
                        Text("=")
                        numericFraction
                    }
                    VStack(spacing: 10) {
                        symbolicFormula
                        HStack(spacing: 8) {
                            Text("=")
                            numericFraction
                        }
                    }
                }
                .font(.system(.headline, design: .rounded).monospacedDigit())
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("h = g × t² / 8, " + calculation.heightEquation)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { meters; finalHeight }
                    VStack(spacing: 4) { meters; finalHeight }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, OpenJumpSpacing.lg)
            .padding(.horizontal, OpenJumpSpacing.sm)
            .background(theme.primaryContainer.opacity(0.42), in: RoundedRectangle(cornerRadius: 12))
        }
        .foregroundStyle(theme.onSurface)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func parameter(_ symbol: String, key: String, value: String) -> some View {
        let title = HStack(spacing: 8) {
            (Text(verbatim: symbol).italic() + Text(verbatim: "\u{200A}"))
                .font(.system(.headline, design: .serif))
                .foregroundStyle(theme.primary)
            Text(AppText.string(key, language: language))
                .foregroundStyle(theme.onSurfaceVariant)
        }
        let number = Text(verbatim: value).fontWeight(.semibold).monospacedDigit()
            .foregroundStyle(theme.onSurface)
        return ViewThatFits(in: .horizontal) {
            HStack { title; Spacer(minLength: 8); number }
            VStack(alignment: .leading, spacing: 4) { title; number }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var symbolicFormula: some View {
        HStack(spacing: 10) {
            (Text(verbatim: "h").italic() + Text(verbatim: "\u{200A}"))
            Text("=")
            fraction {
                HStack(alignment: .top, spacing: 1) {
                    (Text(verbatim: "g").italic()
                        + Text(verbatim: " · ")
                        + Text(verbatim: "t").italic()
                        + Text(verbatim: "\u{200A}"))
                        .padding(.top, 2)
                    Text(verbatim: "2")
                        .font(.system(.caption, design: .serif).weight(.semibold))
                }
            }
        }
        .font(.system(.title3, design: .serif).weight(.medium))
    }

    private var numericFraction: some View {
        fraction {
            HStack(alignment: .top, spacing: 1) {
                Text(verbatim: "\(calculation.gravity) × \(calculation.flightSeconds)")
                    .padding(.top, 2)
                Text(verbatim: "2")
                    .font(.system(.caption2, design: .rounded).weight(.bold))
            }
        }
    }

    private func fraction<Numerator: View>(@ViewBuilder numerator: () -> Numerator) -> some View {
        Grid(verticalSpacing: 3) {
            numerator()
                .padding(.horizontal, 6)
            Capsule().frame(height: 1.5)
                .gridCellUnsizedAxes(.horizontal)
            Text(verbatim: "8")
        }
    }

    private var meters: some View {
        Text(verbatim: calculation.meters)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(theme.onSurfaceVariant)
    }

    private var finalHeight: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: "≈")
            Text(verbatim: result.valueString)
                .font(.system(.title, design: .rounded).bold().monospacedDigit())
            Text(verbatim: result.unitString)
        }
        .font(.headline)
        .foregroundStyle(theme.primary)
    }
}
#endif
