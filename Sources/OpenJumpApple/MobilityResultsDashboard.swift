#if os(iOS)
import SwiftUI
import OpenJumpCore

// MARK: - Mobility Summary Insights

struct MobilitySummaryInsights {
    struct MaxAsymmetry {
        let test: MobilityTest
        let percent: Double
        let diffDisplay: Double
    }

    let measuredCount: Int
    let bilateralCount: Int
    let symmetricCount: Int
    let maxAsymmetry: MaxAsymmetry?
    let improvedSidesCount: Int
    let comparedSidesCount: Int

    static func bilateralAsymmetryPercent(left: Double, right: Double) -> Double? {
        guard left.isFinite, right.isFinite else { return nil }
        let maxAbs = max(abs(left), abs(right))
        guard maxAbs > 1e-6 else { return 0 }
        return abs(left - right) / maxAbs * 100.0
    }

    static func make(
        evaluation: SavedMobilityEvaluation,
        previous: SavedMobilityEvaluation?,
        units: UnitProfile
    ) -> MobilitySummaryInsights {
        var measured = 0
        var bilateral = 0
        var symmetric = 0
        var maxAsym: MaxAsymmetry?
        var improved = 0
        var compared = 0

        for reading in evaluation.readings {
            guard reading.left != nil || reading.right != nil else { continue }
            measured += 1

            if let l = reading.left, let r = reading.right, l.isFinite, r.isFinite {
                bilateral += 1
                if let pct = bilateralAsymmetryPercent(left: l, right: r) {
                    if pct <= 10.0 { symmetric += 1 }
                    let lDisp = mobilityDisplayValue(l, test: reading.test, units: units)
                    let rDisp = mobilityDisplayValue(r, test: reading.test, units: units)
                    if maxAsym == nil || pct > maxAsym!.percent {
                        maxAsym = MaxAsymmetry(
                            test: reading.test,
                            percent: pct,
                            diffDisplay: abs(lDisp - rDisp)
                        )
                    }
                }
            }

            if let prevReading = previous?.readings.first(where: { $0.test == reading.test }) {
                if let currL = reading.left, let prevL = prevReading.left, currL.isFinite, prevL.isFinite {
                    compared += 1
                    if currL > prevL + 1e-6 { improved += 1 }
                }
                if let currR = reading.right, let prevR = prevReading.right, currR.isFinite, prevR.isFinite {
                    compared += 1
                    if currR > prevR + 1e-6 { improved += 1 }
                }
            }
        }

        return MobilitySummaryInsights(
            measuredCount: measured,
            bilateralCount: bilateral,
            symmetricCount: symmetric,
            maxAsymmetry: maxAsym,
            improvedSidesCount: improved,
            comparedSidesCount: compared
        )
    }
}

// MARK: - Modern Mobility Results Dashboard

/// Unified modern result dashboard shared by `MobilityDetailView` and the
/// post-save state of `MobilityFlowView`, matching the Jumps / Encoder / FVP
/// visual language.
struct MobilityResultsDashboard: View {
    let evaluation: SavedMobilityEvaluation
    let previous: SavedMobilityEvaluation?
    let athleteName: String?
    let language: AppLanguage
    let locale: Locale
    let units: UnitProfile
    let colorblindMode: Bool
    var canMeasureAngles: Bool = false
    var onMeasureAngle: ((MobilityTest) -> Void)? = nil
    var measureAccessibilityPrefix: String = "mobility.detail.measure"
    var guideAccessibilityPrefix: String = "mobility.detail.guide"

    @Environment(\.openJumpTheme) private var theme

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        let insights = MobilitySummaryInsights.make(
            evaluation: evaluation,
            previous: previous,
            units: units
        )
        let leftColor = OpenJumpPalette.leftColor(colorblindMode: colorblindMode)
        let rightColor = OpenJumpPalette.rightColor(colorblindMode: colorblindMode)

        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            heroCard(insights: insights)

            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(text("mobility.result.readingsTitle"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)

                ForEach(evaluation.readings, id: \.test) { reading in
                    readingCard(
                        reading: reading,
                        leftColor: leftColor,
                        rightColor: rightColor
                    )
                }
            }

            if !evaluation.notes.isEmpty {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                        Label(text("mobility.notes"), systemImage: "note.text")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.onSurface)
                        Text(verbatim: evaluation.notes)
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - Hero Summary Card

    private func heroCard(insights: MobilitySummaryInsights) -> some View {
        let verdictTint: Color = {
            guard insights.bilateralCount > 0 else { return theme.primary }
            guard let maxA = insights.maxAsymmetry else { return theme.positive }
            if maxA.percent <= 10.0 { return theme.positive }
            return maxA.percent <= 20.0 ? theme.warning : theme.error
        }()

        let headline: String = {
            if insights.bilateralCount == 0 {
                return String(format: text("mobility.result.testsEvaluated"), insights.measuredCount)
            }
            if insights.symmetricCount == insights.bilateralCount {
                return String(
                    format: text("mobility.result.symmetricRatio"),
                    insights.symmetricCount,
                    insights.bilateralCount
                )
            }
            if let maxA = insights.maxAsymmetry {
                let pctText = "\(maxA.percent.formatted(.number.precision(.fractionLength(0)).locale(locale)))%"
                let testName = text("mobility.test.\(maxA.test.rawValue)")
                return String(format: text("mobility.result.maxAsymmetry"), pctText, testName)
            }
            return String(format: text("mobility.result.testsEvaluated"), insights.measuredCount)
        }()

        return OpenJumpCard(surface: .container, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Text(text("mobility.title"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.onPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(theme.primary, in: Capsule())
                    if let athleteName, !athleteName.isEmpty {
                        Text(verbatim: athleteName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(headline)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(verdictTint)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(evaluation.createdAt.formatted(
                        Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
                    ))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                }

                HStack(spacing: OpenJumpSpacing.md) {
                    kpiStat(
                        label: text("mobility.result.kpi.tests"),
                        value: "\(insights.measuredCount)"
                    )
                    Divider().frame(height: 30).overlay(theme.outlineVariant.opacity(0.45))
                    kpiStat(
                        label: text("mobility.result.kpi.symmetry"),
                        value: insights.bilateralCount > 0 ? "\(insights.symmetricCount)/\(insights.bilateralCount)" : "—"
                    )
                    Divider().frame(height: 30).overlay(theme.outlineVariant.opacity(0.45))
                    kpiStat(
                        label: text("mobility.result.kpi.vsPrevious"),
                        value: insights.comparedSidesCount > 0
                            ? "\(insights.improvedSidesCount)/\(insights.comparedSidesCount)"
                            : text("mobility.result.firstSession")
                    )
                }
            }
        }
    }

    private func kpiStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(theme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption2)
                .foregroundStyle(theme.onSurfaceVariant)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Per-Test Bilateral Card

    private func readingCard(
        reading: MobilityReading,
        leftColor: Color,
        rightColor: Color
    ) -> some View {
        let test = reading.test
        let decimals = mobilityDisplayDecimals(for: test, units: units)
        let unit = mobilityDisplayUnit(for: test, units: units)
        let suffix = MobilityFormState.unitSuffix(test: test, unit: unit)

        let asymPct: Double? = {
            guard let l = reading.left, let r = reading.right else { return nil }
            return MobilitySummaryInsights.bilateralAsymmetryPercent(left: l, right: r)
        }()
        let asymTint: Color = {
            guard let asymPct else { return theme.onSurfaceVariant }
            if asymPct <= 10.0 { return theme.positive }
            return asymPct <= 20.0 ? theme.warning : theme.error
        }()

        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                // Header: test name + region + asymmetry pill
                HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text("mobility.test.\(test.rawValue)"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.onSurface)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(text("mobility.region.\(test.region.rawValue)"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    Spacer(minLength: 4)
                    if let asymPct, let l = reading.left, let r = reading.right {
                        let diff = abs(mobilityDisplayValue(l, test: test, units: units) - mobilityDisplayValue(r, test: test, units: units))
                        let diffStr = MobilityFormState.formatValue(diff, locale: locale, decimals: decimals) + suffix
                        let pctStr = "\(asymPct.formatted(.number.precision(.fractionLength(0)).locale(locale)))%"
                        Text(verbatim: asymPct <= 10.0 ? "\(text("mobility.result.symmetric")) · \(pctStr)" : "Δ \(diffStr) · \(pctStr)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(asymTint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(asymTint.opacity(0.12), in: Capsule())
                            .lineLimit(1)
                    }
                }

                // Compact motion guide preview
                MobilityMotionGuide(test: test, language: language)
                    .frame(maxHeight: 96)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                    .accessibilityIdentifier("\(guideAccessibilityPrefix).\(test.rawValue)")

                // 2-Column Side Tiles (Left / Right)
                HStack(spacing: OpenJumpSpacing.sm) {
                    sideTile(test: test, side: .left, value: reading.left, tint: leftColor)
                    sideTile(test: test, side: .right, value: reading.right, tint: rightColor)
                }

                // Proportional bilateral balance bar
                if let l = reading.left, let r = reading.right,
                   l.isFinite, r.isFinite, max(l, r) > 0 {
                    let maxVal = max(abs(l), abs(r))
                    HStack(spacing: 6) {
                        balanceBar(fraction: abs(l) / maxVal, tint: leftColor, trailing: true)
                        Rectangle()
                            .fill(theme.outlineVariant.opacity(0.6))
                            .frame(width: 1, height: 12)
                        balanceBar(fraction: abs(r) / maxVal, tint: rightColor, trailing: false)
                    }
                    .accessibilityHidden(true)
                }

                // Optional linked Angle Studio action
                if let onMeasureAngle {
                    if canMeasureAngles {
                        Button {
                            onMeasureAngle(test)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "angle")
                                Text(verbatim: "\(text("mobility.angle.measure")) · \(text(MobilityAngleLink.template(for: test).titleKey))")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(theme.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("\(measureAccessibilityPrefix).\(test.rawValue)")
                    } else {
                        Text(text("mobility.angle.ownerUnavailable"))
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("mobility.detail.measureUnavailable.\(test.rawValue)")
                    }
                }
            }
        }
    }

    private func sideTile(
        test: MobilityTest,
        side: MobilitySide,
        value: Double?,
        tint: Color
    ) -> some View {
        let label = text(side == .left ? "jumps.setup.left" : "jumps.setup.right")
        let decimals = mobilityDisplayDecimals(for: test, units: units)
        let suffix = MobilityFormState.unitSuffix(test: test, unit: mobilityDisplayUnit(for: test, units: units))
        let formatted = value.map {
            MobilityFormState.formatValue(
                mobilityDisplayValue($0, test: test, units: units),
                locale: locale,
                decimals: decimals
            ) + suffix
        } ?? "—"

        let deltaInfo: (text: String, color: Color)? = {
            guard let current = value, let previous,
                  let prevVal = previous.readings.first(where: { $0.test == test })
                    .flatMap({ side == .left ? $0.left : $0.right }) else {
                return nil
            }
            let diff = mobilityDisplayValue(current, test: test, units: units)
                - mobilityDisplayValue(prevVal, test: test, units: units)
            let formattedDiff = MobilityFormState.formatDifference(
                current: mobilityDisplayValue(current, test: test, units: units),
                previous: mobilityDisplayValue(prevVal, test: test, units: units),
                locale: locale,
                decimals: decimals
            )
            let color: Color = diff > 1e-6 ? theme.positive : (diff < -1e-6 ? theme.warning : theme.onSurfaceVariant)
            return (formattedDiff, color)
        }()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                Spacer()
                if let deltaInfo {
                    Text(verbatim: deltaInfo.text)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(deltaInfo.color)
                }
            }
            Text(verbatim: formatted)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(theme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                .stroke(tint.opacity(0.22), lineWidth: 0.9)
        )
    }

    private func balanceBar(fraction: Double, tint: Color, trailing: Bool) -> some View {
        GeometryReader { proxy in
            let w = proxy.size.width * CGFloat(max(0, min(1, fraction)))
            ZStack(alignment: trailing ? .trailing : .leading) {
                Capsule().fill(theme.surfaceContainerHigh).frame(height: 6)
                Capsule().fill(tint.opacity(0.85)).frame(width: max(4, w), height: 6)
            }
        }
        .frame(height: 6)
    }
}
#endif
