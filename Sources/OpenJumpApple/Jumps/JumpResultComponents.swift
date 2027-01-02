#if os(iOS)
import SwiftUI
import UIKit
import OpenJumpCore

/// Compact proportional phase bar reconstructed from marked source PTS.
/// Display-only, like the Android `ResultTimeline`; never feeds metrics.
struct JumpPhaseTimelineView: View {
    let timeline: JumpPhaseTimeline
    let language: AppLanguage
    let locale: Locale
    let accessibilityIdentifier: String
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: OpenJumpSpacing.sm) {
                    Text(AppText.string("jumps.timeline.title", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(verbatim: totalText)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                GeometryReader { proxy in
                    let count = timeline.segments.count
                    let spacing: CGFloat = 2
                    let available = max(proxy.size.width - spacing * CGFloat(max(count - 1, 0)), 0)
                    HStack(spacing: spacing) {
                        ForEach(timeline.segments, id: \.kind) { segment in
                            let width = available * CGFloat(segment.durationUs) / CGFloat(max(timeline.totalDurationUs, 1))
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(color(for: segment.kind))
                                .frame(width: max(width, 4), height: 14)
                        }
                    }
                    .frame(width: proxy.size.width, alignment: .leading)
                }
                .frame(height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(timeline.segments, id: \.kind) { segment in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(color(for: segment.kind))
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(phaseTitle(segment.kind))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                            Spacer(minLength: 8)
                            Text(verbatim: durationText(segment.durationUs))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(theme.onSurface)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }

    private var totalText: String {
        String(
            format: AppText.string("jumps.timeline.total", language: language),
            durationText(timeline.totalDurationUs)
        )
    }

    private func phaseTitle(_ kind: JumpPhaseKind) -> String {
        switch kind {
        case .preparation: return AppText.string("jumps.timeline.preparation", language: language)
        case .contact: return AppText.string("metric.CONTACT_TIME_MS", language: language)
        case .flight: return AppText.string("metric.FLIGHT_TIME_MS", language: language)
        }
    }

    private func color(for kind: JumpPhaseKind) -> Color {
        switch kind {
        case .preparation: return theme.dataBlue
        case .contact: return theme.warning
        case .flight: return theme.primary
        }
    }

    private func durationText(_ durationUs: Int64) -> String {
        let milliseconds = Double(durationUs) / 1_000.0
        let value = milliseconds.formatted(
            .number.precision(.fractionLength(0...1)).locale(locale)
        )
        return "\(value) ms"
    }

    private var accessibilitySummary: String {
        let parts = timeline.segments.map { segment in
            "\(phaseTitle(segment.kind)) \(durationText(segment.durationUs))"
        }.joined(separator: "; ")
        return "\(AppText.string("jumps.timeline.title", language: language)): \(parts); \(totalText)."
    }
}

func jumpEventTitle(_ kind: JumpEventKind, language: AppLanguage) -> String {
    let key: String
    switch kind {
    case .movementStart: key = "jumps.event.movementStart"
    case .initialContact: key = "jumps.event.initialContact"
    case .takeoff: key = "jumps.event.takeoff"
    case .landing: key = "jumps.event.landing"
    }
    return AppText.string(key, language: language)
}

func jumpEventMarkerColor(_ kind: JumpEventKind, theme: OpenJumpThemeColors) -> Color {
    switch kind {
    case .movementStart: return theme.warning
    case .initialContact: return theme.dataBlue
    case .takeoff: return theme.primary
    case .landing: return theme.positive
    }
}

// MARK: - Helpers

private func jumpProtocolSymbol(_ protocolKey: SavedProtocol) -> String {
    switch protocolKey {
    case .cmj, .abalakov: return "figure.run"
    case .sj: return "figure.stand"
    case .dropJump: return "arrow.down.to.line.compact"
    case .unilateral: return "figure.walk"
    case .horizontal: return "arrow.left.and.right"
    case .asymmetry: return "arrow.left.arrow.right"
    }
}

private func jumpMetricSymbol(_ key: String) -> String {
    switch key.uppercased() {
    case "HEIGHT_CM", "JUMP_HEIGHT": return "arrow.up.to.line"
    case "FLIGHT_TIME_MS": return "timer"
    case "TAKEOFF_VELOCITY_MPS": return "arrow.up.circle"
    case "TIME_TO_TAKEOFF_MS": return "hourglass"
    case "CONTACT_TIME_MS": return "arrow.down.to.line"
    case "RSI", "RSI_MOD": return "bolt.fill"
    case "DISTANCE_M", "DISTANCE_CM": return "ruler"
    case "MEAN_HORIZONTAL_VELOCITY_MPS": return "speedometer"
    case "ESTIMATED_PEAK_POWER_SAYERS_W": return "bolt.circle.fill"
    case "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG": return "flame.fill"
    case "ESTIMATED_POTENTIAL_ENERGY_J", "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J": return "atom"
    case "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS": return "arrow.up.forward.circle.fill"
    case "RELATIVE_JUMP_HEIGHT_PERCENT", "RELATIVE_HORIZONTAL_DISTANCE_PERCENT": return "figure.stand"
    default: return "chart.bar.fill"
    }
}

private func formatPrimaryValue(
    key: String,
    unit: String,
    value: Double,
    units: UnitProfile,
    locale: Locale
) -> FormattedMetricParts? {
    guard let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) else {
        return nil
    }
    return formattedMetricParts(metric, units: units, locale: locale)
}

// MARK: - Redesigned jump overview

/// Visual header for a jump result: tonal hero with the primary metric,
/// athlete comparison strip (PR / delta), protocol badge, uncertainty & FPS
/// pills, followed by a responsive 2-column grid of direct secondary metrics.
struct JumpResultOverview: View {
    let protocolKey: SavedProtocol
    let metrics: [SavedMetric]
    let athleteName: String?
    let date: Date?
    let sourceText: String?
    let fps: Int?
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    let events: [JumpEventMark]
    let primaryAccessibilityID: String
    var insights: JumpResultInsights? = nil
    var showHeightBreakdownInline: Bool = false
    var onReviewMarks: (() -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let primary = ProtocolPresentation.primaryMetric(in: metrics, protocolKey: protocolKey)
        let secondaries = metrics.filter { $0.ordinal != primary?.ordinal }
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            if let primary {
                hero(primary)
            }
            if showHeightBreakdownInline && protocolKey != .dropJump { heightCalculation }
            if !secondaries.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: OpenJumpSpacing.sm), GridItem(.flexible(), spacing: OpenJumpSpacing.sm)],
                    spacing: OpenJumpSpacing.sm
                ) {
                    ForEach(secondaries, id: \.ordinal) { metric in
                        metricTile(metric)
                    }
                }
            }
            if showHeightBreakdownInline && protocolKey == .dropJump { heightCalculation }
        }
    }

    @ViewBuilder
    private var heightCalculation: some View {
        if TemporalJumpDraft.supportedProtocols.contains(protocolKey),
           let calculation = JumpHeightCalculation(events: events, metrics: metrics, locale: locale) {
            let result = formattedMetricParts(calculation.height, units: units, locale: locale)
            DisclosureGroup {
                JumpHeightBreakdown(calculation: calculation, result: result, language: language)
                    .padding(.bottom, OpenJumpSpacing.md)
            } label: {
                Label(AppText.string("jumps.height.calculation", language: language), systemImage: "function")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
            .tint(theme.primary)
            .accessibilityIdentifier("jumps.height.calculation")
        }
    }

    private func hero(_ primary: SavedMetric) -> some View {
        let parts = formattedMetricParts(primary, units: units, locale: locale)
        let name = metricName(primary.key, language: language)
        let isDark = colorScheme == .dark
        let sensitivityParts: FormattedMetricParts? = insights?.primaryUncertaintyHalfSpan.flatMap {
            formatPrimaryValue(key: primary.key, unit: primary.unit, value: $0, units: units, locale: locale)
        }
        let sensitivitySentence: String? = sensitivityParts.map {
            String(
                format: AppText.string("jumps.result.sensitivityInline", language: language),
                locale: locale,
                $0.combined
            )
        }
        let comparisonSpokenText: String? = {
            guard let status = insights?.recordStatus else { return nil }
            switch status {
            case .firstRecord:
                return AppText.string("jumps.result.firstRecord", language: language)
            case .newPersonalRecord(let delta):
                let deltaText = formatPrimaryValue(
                    key: primary.key, unit: primary.unit, value: abs(delta), units: units, locale: locale
                )?.combined
                let prLabel = AppText.string("jumps.result.newPR", language: language)
                return deltaText.map { "\(prLabel) +\($0)" } ?? prLabel
            case .tiedRecord(let best):
                let tiedLabel = AppText.string("jumps.result.tiedPR", language: language)
                let bestText = formatPrimaryValue(
                    key: primary.key, unit: primary.unit, value: best, units: units, locale: locale
                )?.combined
                return bestText.map { "\(tiedLabel) \($0)" } ?? tiedLabel
            case .nearOrBelowBest(let best, _):
                var items: [String] = []
                if let deltaPrev = insights?.deltaFromPrevious,
                   let prevParts = formatPrimaryValue(
                       key: primary.key, unit: primary.unit, value: abs(deltaPrev), units: units, locale: locale
                   ) {
                    let sign = deltaPrev >= 0 ? "+" : "−"
                    items.append("\(sign)\(prevParts.combined) \(AppText.string("jumps.result.vsPrevious", language: language))")
                }
                if let bestText = formatPrimaryValue(
                    key: primary.key, unit: primary.unit, value: best, units: units, locale: locale
                )?.combined {
                    items.append("PR \(bestText)")
                }
                return items.isEmpty ? nil : items.joined(separator: ", ")
            }
        }()
        let accessibilitySummary = [
            "\(name), \(parts.combined)",
            comparisonSpokenText,
            sensitivitySentence
        ].compactMap { $0 }.joined(separator: ". ")

        let showReviewMarksButton = insights?.isImprovementWithinFrameSensitivity == true && onReviewMarks != nil

        return VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                theme.primary.opacity(isDark ? 0.32 : 0.17),
                                theme.surfaceContainerHigh,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: jumpProtocolSymbol(protocolKey))
                    .font(.system(size: 132, weight: .bold))
                    .foregroundStyle(theme.primary.opacity(isDark ? 0.18 : 0.10))
                    .offset(x: 38, y: 46)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(theme.primary.opacity(0.24), lineWidth: 1)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
                        Label(
                            AppText.string(protocolKey.titleKey, language: language),
                            systemImage: jumpProtocolSymbol(protocolKey)
                        )
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.surface.opacity(0.78), in: Capsule())
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        if let athleteName, !athleteName.isEmpty {
                            Text(verbatim: athleteName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .lineLimit(1)
                        }
                    }
                    Text(name.uppercased())
                        .font(.caption.weight(.bold))
                        .tracking(1.0)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.top, 2)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: parts.valueString)
                            .font(.system(size: 56, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.62)
                        Text(verbatim: parts.unitString)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                            .lineLimit(1)
                    }

                    if let insights, let status = insights.recordStatus {
                        comparisonStrip(insights: insights, status: status, primary: primary)
                    }

                    if date != nil || sourceText != nil || (fps ?? 0) > 0 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if let date {
                                    infoPill(
                                        date.formatted(
                                            Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
                                        ),
                                        icon: "calendar"
                                    )
                                }
                                if let sourceText {
                                    infoPill(sourceText, icon: "video")
                                }
                                if let fps, fps > 0 {
                                    infoPill("\(fps) FPS", icon: "gauge.with.dots.needle.50percent")
                                }
                            }
                        }
                        .padding(.top, 2)
                    }

                    if let sensitivitySentence {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "plusminus")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                            Text(verbatim: sensitivitySentence)
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(OpenJumpSpacing.lg)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
            .accessibilityIdentifier(primaryAccessibilityID)

            if showReviewMarksButton, let onReviewMarks {
                Button {
                    onReviewMarks()
                } label: {
                    Label(AppText.string("jumps.result.reviewMarks", language: language), systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(theme.primaryContainer.opacity(0.45), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("jumps.result.reviewMarks")
            }
        }
    }

    @ViewBuilder
    private func comparisonStrip(
        insights: JumpResultInsights,
        status: JumpResultInsights.RecordStatus,
        primary: SavedMetric
    ) -> some View {
        HStack(spacing: 6) {
            switch status {
            case .newPersonalRecord(let delta):
                let deltaText = formatPrimaryValue(
                    key: primary.key, unit: primary.unit, value: abs(delta), units: units, locale: locale
                )?.combined
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.caption2.weight(.bold))
                    Text(AppText.string("jumps.result.newPR", language: language))
                        .font(.caption.weight(.bold))
                    if let deltaText {
                        Text(verbatim: "+\(deltaText)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(theme.onPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(theme.positive, in: Capsule())

            case .tiedRecord(let best):
                HStack(spacing: 4) {
                    Image(systemName: "equal.circle.fill")
                        .font(.caption2.weight(.bold))
                    Text(AppText.string("jumps.result.tiedPR", language: language))
                        .font(.caption.weight(.bold))
                    if let bestParts = formatPrimaryValue(
                        key: primary.key, unit: primary.unit, value: best, units: units, locale: locale
                    ) {
                        Text(verbatim: bestParts.combined)
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(theme.surface.opacity(0.85), in: Capsule())

            case .firstRecord:
                HStack(spacing: 4) {
                    Image(systemName: "star")
                        .font(.caption2.weight(.bold))
                    Text(AppText.string("jumps.result.firstRecord", language: language))
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(theme.surface.opacity(0.82), in: Capsule())

            case .nearOrBelowBest(let best, _):
                if let deltaPrev = insights.deltaFromPrevious,
                   let parts = formatPrimaryValue(
                    key: primary.key, unit: primary.unit, value: abs(deltaPrev), units: units, locale: locale
                   ) {
                    let positive = deltaPrev >= 0
                    let sign = positive ? "+" : "−"
                    let arrow = positive ? "arrow.up.right" : "arrow.down.right"
                    let color = positive ? theme.positive : theme.warning
                    HStack(spacing: 4) {
                        Image(systemName: arrow)
                            .font(.caption2.weight(.bold))
                        Text(verbatim: "\(sign)\(parts.combined) \(AppText.string("jumps.result.vsPrevious", language: language))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                    }
                    .foregroundStyle(color)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(color.opacity(0.14), in: Capsule())
                }
                if let bestParts = formatPrimaryValue(
                    key: primary.key, unit: primary.unit, value: best, units: units, locale: locale
                ) {
                    Text(verbatim: "PR \(bestParts.combined)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(theme.surface.opacity(0.75), in: Capsule())
                        .lineLimit(1)
                }
            }
        }
    }

    private func infoPill(_ text: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
            Text(verbatim: text)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(theme.onSurfaceVariant)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(theme.surface.opacity(0.72), in: Capsule())
    }

    private func metricTile(_ metric: SavedMetric) -> some View {
        let parts = formattedMetricParts(metric, units: units, locale: locale)
        let name = metricName(metric.key, language: language)
        return HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.primary.opacity(0.13))
                    .frame(width: 34, height: 34)
                Image(systemName: jumpMetricSymbol(metric.key))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(verbatim: parts.valueString)
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(verbatim: parts.unitString)
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.38), lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(parts.combined)")
    }
}

// MARK: - Key frames strip

/// Horizontal strip of real frame thumbnails extracted at the marked jump events.
/// Tapping any thumbnail opens the Video tab positioned at that exact event.
struct JumpKeyFramesCard: View {
    let photos: [JumpKeyFramePhoto]
    let language: AppLanguage
    let locale: Locale
    let onSelectEvent: (JumpEventMark) -> Void
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Label(AppText.string("jumps.result.keyFrames", language: language), systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                HStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(photos) { photo in
                        let mark = photo.mark
                        let color = jumpEventMarkerColor(mark.kind, theme: theme)
                        let seconds = JumpMath.usToSeconds(mark.ptsUs)
                            .formatted(.number.precision(.fractionLength(3)).locale(locale))
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            onSelectEvent(mark)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                GeometryReader { geo in
                                    Image(uiImage: photo.image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .clipped()
                                }
                                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                .background(Color.black)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(color.opacity(0.45), lineWidth: 1)
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Circle().fill(color).frame(width: 6, height: 6)
                                        Text(jumpEventTitle(mark.kind, language: language))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(theme.onSurface)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                    }
                                    Text(verbatim: "F\(mark.frameIndex + 1) · \(seconds) s")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("jumps.result.keyFrame.\(mark.kind.rawValue)")
                    }
                }
            }
        }
    }
}

// MARK: - Visible estimated performance card

/// Displays athlete-dependent estimates directly (power, relative power,
/// impulse, energies, % stature), clearly labelled as Estimated.
struct JumpEstimatedPerformanceCard: View {
    let metrics: [SavedMetric]
    let protocolKey: SavedProtocol
    let athlete: Athlete?
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        if let athlete, athlete.weightKg != nil || athlete.heightCm != nil {
            let estimates = JumpEstimates.calculate(
                protocolKey: protocolKey,
                metrics: metrics,
                athlete: AthleteAnthropometrics(athlete: athlete)
            )
            if !estimates.isEmpty {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            Image(systemName: "bolt.circle.fill")
                                .foregroundStyle(theme.primary)
                            Text(AppText.string("jumps.results.estimates", language: language))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.onSurface)
                            Spacer()
                            Text(AppText.string("jumps.result.estimatedBadge", language: language))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.surfaceContainerHigh, in: Capsule())
                        }
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: OpenJumpSpacing.sm), GridItem(.flexible(), spacing: OpenJumpSpacing.sm)],
                            spacing: OpenJumpSpacing.sm
                        ) {
                            ForEach(estimates, id: \.ordinal) { metric in
                                let parts = formattedMetricParts(metric, units: units, locale: locale)
                                let name = metricName(metric.key, language: language)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Image(systemName: jumpMetricSymbol(metric.key))
                                            .font(.caption2)
                                            .foregroundStyle(theme.primary)
                                        Text(name)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                                        Text(verbatim: parts.valueString)
                                            .font(.headline.bold().monospacedDigit())
                                            .foregroundStyle(theme.onSurface)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                        Text(verbatim: parts.unitString)
                                            .font(.caption2)
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(OpenJumpSpacing.sm)
                                .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                                .background(theme.surfaceContainerHigh.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(name), \(parts.combined)")
                            }
                        }
                        Text(AppText.string("jumps.results.estimatesNote", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityIdentifier("jumps.results.estimates")
            }
        }
    }
}

// MARK: - Same-day bilateral asymmetry card

/// Side-to-side comparison shown for unilateral jumps when both legs have
/// attempts on the same calendar day.
struct JumpBilateralCard: View {
    let group: BilateralDayGroup
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        if let best = group.best {
            let asym = best.asymmetryPercent
            let asymColor: Color = asym < 10 ? theme.positive : (asym <= 15 ? theme.warning : theme.error)
            let leftText = formatPrimaryValue(
                key: group.metricKey, unit: group.unit, value: best.leftValue, units: units, locale: locale
            )?.combined ?? "—"
            let rightText = formatPrimaryValue(
                key: group.metricKey, unit: group.unit, value: best.rightValue, units: units, locale: locale
            )?.combined ?? "—"
            let asymText = asym.formatted(.number.precision(.fractionLength(1)).locale(locale)) + "%"
            let higherText: String = {
                switch best.higherSide {
                case .left: return AppText.string("history.left", language: language)
                case .right: return AppText.string("history.right", language: language)
                case nil: return AppText.string("bilateral.tie", language: language)
                }
            }()

            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Image(systemName: "arrow.left.arrow.right")
                            .foregroundStyle(theme.primary)
                        Text(AppText.string("bilateral.title", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                        Spacer()
                        Text(verbatim: "\(AppText.string("bilateral.asymmetry", language: language)) \(asymText)")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(asymColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(asymColor.opacity(0.14), in: Capsule())
                    }
                    HStack(spacing: OpenJumpSpacing.sm) {
                        sideTile(
                            label: AppText.string("history.left", language: language),
                            value: leftText,
                            dominant: best.higherSide == .left
                        )
                        sideTile(
                            label: AppText.string("history.right", language: language),
                            value: rightText,
                            dominant: best.higherSide == .right
                        )
                    }
                    HStack {
                        Text(AppText.string("bilateral.higherSide", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Text(verbatim: higherText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                    }
                    Text(AppText.string("guidance.limits.bilateral", language: language))
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("jumps.result.bilateral")
        }
    }

    private func sideTile(label: String, value: String, dominant: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(dominant ? theme.primary : theme.onSurfaceVariant)
            Text(verbatim: value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(theme.onSurface)
        }
        .padding(OpenJumpSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            dominant ? theme.primary.opacity(0.12) : theme.surfaceContainerHigh.opacity(0.65),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(dominant ? theme.primary.opacity(0.35) : Color.clear, lineWidth: 1)
        )
    }
}

// MARK: - Recent trend bar chart

/// Compact iOS 16-safe bar chart of the athlete's latest comparable jumps
/// highlighting the current attempt.
struct JumpRecentTrendCard: View {
    let insights: JumpResultInsights
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        let points = insights.trendPoints
        if points.count >= 2,
           let minVal = points.map(\.value).min(),
           let maxVal = points.map(\.value).max(),
           maxVal > 0 {
            let floorVal = max(0, minVal * 0.82)
            let span = max(maxVal - floorVal, maxVal * 0.05)

            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Image(systemName: "chart.bar.fill")
                            .foregroundStyle(theme.primary)
                        Text(AppText.string("jumps.result.recentTrend", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                        Spacer()
                        if let avg = insights.recentAverage,
                           insights.recentAverageCount >= 2,
                           let avgText = formatPrimaryValue(
                            key: insights.primaryMetricKey, unit: insights.primaryUnit, value: avg, units: units, locale: locale
                           )?.combined {
                            Text(verbatim: String(
                                format: AppText.string("jumps.result.averageOfPrevious", language: language),
                                locale: locale,
                                insights.recentAverageCount,
                                avgText
                            ))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.onSurfaceVariant)
                        }
                    }

                    GeometryReader { geo in
                        let barAreaHeight: CGFloat = 78
                        let avgFraction: CGFloat? = insights.recentAverage.map { avg in
                            CGFloat(min(max((avg - floorVal) / span, 0.05), 1.0))
                        }
                        ZStack(alignment: .bottom) {
                            if let avgFraction {
                                Rectangle()
                                    .fill(theme.onSurfaceVariant.opacity(0.32))
                                    .frame(height: 1)
                                    .offset(y: -(barAreaHeight * avgFraction) - 18)
                            }
                            HStack(alignment: .bottom, spacing: 6) {
                                ForEach(points) { point in
                                    let frac = CGFloat(min(max((point.value - floorVal) / span, 0.14), 1.0))
                                    let label = formatPrimaryValue(
                                        key: insights.primaryMetricKey,
                                        unit: insights.primaryUnit,
                                        value: point.value,
                                        units: units,
                                        locale: locale
                                    )?.valueString ?? ""
                                    let dayText = point.date.formatted(
                                        Date.FormatStyle().day().month(.abbreviated).locale(locale)
                                    )
                                    VStack(spacing: 3) {
                                        Text(verbatim: label)
                                            .font(.caption2.monospacedDigit().weight(point.isCurrent ? .bold : .regular))
                                            .foregroundStyle(point.isCurrent ? theme.primary : theme.onSurfaceVariant)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.65)
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(point.isCurrent ? theme.primary : theme.primary.opacity(0.32))
                                            .frame(height: barAreaHeight * frac)
                                        Text(verbatim: dayText)
                                            .font(.system(size: 9).monospacedDigit())
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.7)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                    }
                    .frame(height: 116)
                }
            }
            .accessibilityIdentifier("jumps.result.trend")
        }
    }
}

// MARK: - Unified collapsible technical detail card

/// Single collapsed card gathering the height formula breakdown, full ±1-frame
/// sensitivity table, marked events, and metadata/timing disclosure.
struct JumpTechnicalDetailCard<Metadata: View>: View {
    let protocolKey: SavedProtocol
    let metrics: [SavedMetric]
    let events: [JumpEventMark]
    let sensitivity: TemporalSensitivityResult?
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    var legacyNotice: String? = nil
    @ViewBuilder let metadata: () -> Metadata

    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    if TemporalJumpDraft.supportedProtocols.contains(protocolKey),
                       let calculation = JumpHeightCalculation(events: events, metrics: metrics, locale: locale) {
                        let result = formattedMetricParts(calculation.height, units: units, locale: locale)
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                            Label(AppText.string("jumps.height.calculation", language: language), systemImage: "function")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(theme.primary)
                            JumpHeightBreakdown(calculation: calculation, result: result, language: language)
                        }
                        .accessibilityIdentifier("jumps.height.calculation")
                    }

                    if let sensitivity, !sensitivity.ranges.isEmpty {
                        Divider().overlay(theme.outlineVariant.opacity(0.35))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(AppText.string("jumps.results.sensitivity", language: language))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(theme.primary)
                            Text(AppText.string("jumps.results.sensitivityNote", language: language))
                                .font(.caption2)
                                .foregroundStyle(theme.onSurfaceVariant)
                            ForEach(sensitivity.ranges, id: \.key) { range in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(metricName(range.key, language: language))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                    Spacer(minLength: 8)
                                    Text(verbatim: sensitivityRangeText(range))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(theme.onSurface)
                                        .multilineTextAlignment(.trailing)
                                }
                            }
                        }
                        .accessibilityIdentifier("jumps.results.sensitivity")
                    }

                    if !events.isEmpty {
                        Divider().overlay(theme.outlineVariant.opacity(0.35))
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(events.enumerated()), id: \.offset) { element in
                                let mark = element.element
                                let timeText = JumpMath.usToSeconds(mark.ptsUs)
                                    .formatted(.number.precision(.fractionLength(3)).locale(locale)) + " s"
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle()
                                        .fill(jumpEventMarkerColor(mark.kind, theme: theme))
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(jumpEventTitle(mark.kind, language: language))
                                            .font(.caption.weight(.semibold))
                                        Text(verbatim: "\(AppText.string("jumps.video.frame", language: language)) \(mark.frameIndex + 1) · \(timeText)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(theme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    } else if let legacyNotice {
                        Divider().overlay(theme.outlineVariant.opacity(0.35))
                        Text(verbatim: legacyNotice)
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("measurement.legacyNotice")
                    }

                    Divider().overlay(theme.outlineVariant.opacity(0.35))
                    metadata()
                }
                .padding(.top, OpenJumpSpacing.sm)
            } label: {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .foregroundStyle(theme.primary)
                    Text(AppText.string("jumps.result.technicalDetails", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                }
            }
        }
    }

    private func formatRangeValue(_ range: TemporalMetricRange, _ value: Double) -> String {
        guard let metric = try? SavedMetric(key: range.key, unit: range.unit, value: value, ordinal: 0) else {
            return "\(value)"
        }
        return formattedMetric(metric, units: units, locale: locale)
    }

    private func sensitivityRangeText(_ range: TemporalMetricRange) -> String {
        "\(formatRangeValue(range, range.minimum)) – \(formatRangeValue(range, range.maximum)) (\(formatRangeValue(range, range.base)))"
    }
}
#endif
