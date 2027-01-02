#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Progress chart for one athlete's series (Slice 5C). Built with
/// SwiftUI `Canvas`/`Path` only — deliberately no `Charts` import (the
/// xtool SDK does not ship it). Consumes `AthleteProgressSeries` and
/// `ProgressDailyPoint` from the pure core.
struct ProgressChartsView: View {
    let seriesList: [AthleteProgressSeries]
    let language: AppLanguage
    let locale: Locale
    let units: UnitProfile
    let colorblindMode: Bool

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedIndex = 0
    @State private var granularity: Granularity = .attempts

    private enum Granularity: String, CaseIterable {
        case attempts
        case daily
    }

    private var selectedSeries: AthleteProgressSeries? {
        guard !seriesList.isEmpty else { return nil }
        return seriesList.indices.contains(selectedIndex) ? seriesList[selectedIndex] : seriesList[0]
    }

    private var accent: Color {
        OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if let series = selectedSeries {
                // Compute chart data once per body render; downsampling is
                // visual only and summaries/accessibility keep full extremes.
                let data = chartData(for: series)
                if seriesList.count > 1 {
                    Picker(AppText.string("charts.title", language: language), selection: $selectedIndex) {
                        ForEach(seriesList.indices, id: \.self) { index in
                            Text(verbatim: seriesLabel(seriesList[index].seriesKey)).tag(index)
                        }
                    }
                    .accessibilityIdentifier("charts.series")
                }
                Picker(AppText.string("charts.title", language: language), selection: $granularity) {
                    Text(AppText.string("charts.attempts", language: language)).tag(Granularity.attempts)
                    Text(AppText.string("charts.daily", language: language)).tag(Granularity.daily)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("charts.granularity")
                chart(series: series, data: data)
                    .frame(height: 220)
                    .padding(.vertical, 4)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("charts.canvas")
                Text(verbatim: summaryText(series: series, data: data))
                    .font(.caption).foregroundColor(.secondary)
                    .accessibilityIdentifier("charts.summary")
            }
        }
    }

    // MARK: - Canvas chart

    private func chartData(for series: AthleteProgressSeries) -> (values: [Double], xs: [Double]) {
        switch granularity {
        case .attempts:
            return (
                series.points.map(\.value),
                ProgressSeriesBuilder.xPositions(for: series.points.map(\.date))
            )
        case .daily:
            let daily = ProgressSeriesBuilder.dailyPoints(in: series)
            return (
                daily.map(\.averageValue),
                ProgressSeriesBuilder.xPositions(for: daily.map(\.dayStart))
            )
        }
    }

    @ViewBuilder
    private func chart(
        series: AthleteProgressSeries,
        data: (values: [Double], xs: [Double])
    ) -> some View {
        let values = data.values
        let xs = data.xs
        // Peak-preserving visual decimation: the Canvas draws at most 240
        // markers/segments while domain, extrema and references use the full
        // series. Original values are never smoothed or averaged.
        let visualIndices = ChartDownsampler.selectedIndices(
            xs: xs, ys: values, maxPoints: ChartDownsampler.defaultMaxPoints
        )
        let visualValues = visualIndices.map { values[$0] }
        let visualXs = visualIndices.map { xs[$0] }
        let accentColor = accent
        let personalBest = series.personalBest.value
        Canvas { context, size in
            guard !visualValues.isEmpty else { return }
            let leftInset: CGFloat = 62
            let rightInset: CGFloat = 62
            let insetY: CGFloat = 18
            let rawMin = min(values.min() ?? 0, personalBest)
            let rawMax = max(values.max() ?? 0, personalBest)
            var span = rawMax - rawMin
            if span == 0 { span = max(abs(rawMax) * 0.1, 1.0) }
            let pad = span * 0.12
            let domainMin = rawMin - pad
            let domainMax = rawMax + pad

            func xPosition(_ index: Int) -> CGFloat {
                let fraction = visualXs.indices.contains(index) ? CGFloat(visualXs[index]) : 0
                return leftInset + fraction * (size.width - leftInset - rightInset)
            }
            func yPosition(_ value: Double) -> CGFloat {
                let fraction = CGFloat((value - domainMin) / (domainMax - domainMin))
                return size.height - insetY - fraction * (size.height - 2 * insetY)
            }

            // Hairline horizontal reference bounds.
            var boundsPath = Path()
            boundsPath.move(to: CGPoint(x: leftInset, y: insetY))
            boundsPath.addLine(to: CGPoint(x: size.width - rightInset, y: insetY))
            boundsPath.move(to: CGPoint(x: leftInset, y: size.height - insetY))
            boundsPath.addLine(to: CGPoint(x: size.width - rightInset, y: size.height - insetY))
            context.stroke(boundsPath, with: .color(Color.secondary.opacity(0.18)), lineWidth: 0.75)

            // Personal-best dashed reference.
            let bestY = yPosition(personalBest)
            var bestPath = Path()
            bestPath.move(to: CGPoint(x: leftInset, y: bestY))
            bestPath.addLine(to: CGPoint(x: size.width - rightInset, y: bestY))
            context.stroke(
                bestPath,
                with: .color(accentColor.opacity(0.6)),
                style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])
            )

            // Polyline over the peak-preserving visual subset.
            if visualValues.count > 1 {
                var line = Path()
                line.move(to: CGPoint(x: xPosition(0), y: yPosition(visualValues[0])))
                for index in 1..<visualValues.count {
                    line.addLine(to: CGPoint(x: xPosition(index), y: yPosition(visualValues[index])))
                }
                context.stroke(line, with: .color(accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }

            // Markers (bounded visual count; full-series min/max domain above).
            for index in visualValues.indices {
                let center = CGPoint(x: xPosition(index), y: yPosition(visualValues[index]))
                let marker = Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
                context.fill(marker, with: .color(accentColor))
            }

            // Min/max axis labels.
            let minLabel = formatted(series, values.min() ?? 0)
            let maxLabel = formatted(series, values.max() ?? 0)
            context.draw(
                Text(verbatim: maxLabel).font(.caption2).foregroundColor(.secondary),
                at: CGPoint(x: leftInset - 6, y: insetY), anchor: .trailing
            )
            context.draw(
                Text(verbatim: minLabel).font(.caption2).foregroundColor(.secondary),
                at: CGPoint(x: leftInset - 6, y: size.height - insetY), anchor: .trailing
            )
            let bestLabel = formatted(series, personalBest)
            context.draw(
                Text(verbatim: bestLabel).font(.caption2).foregroundColor(.secondary),
                at: CGPoint(x: size.width - rightInset + 6, y: bestY), anchor: .leading
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary(series: series, values: values))
    }

    // MARK: - Labels

    private func seriesLabel(_ key: PersonalRecordSeriesKey) -> String {
        var label = AppText.string(key.protocolKey.titleKey, language: language)
        if let side = key.side {
            label += " · " + AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
        }
        if let dropHeightCm = key.dropHeightCm {
            let displayed = MeasurementPresentation.shortLength(dropHeightCm, as: units.shortLength)
            label += " · " + displayed.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
                + " " + units.shortLength.rawValue
        }
        return label
    }

    private func formatted(_ series: AthleteProgressSeries, _ value: Double) -> String {
        guard let metric = try? SavedMetric(
            key: series.personalBest.metricKey, unit: series.personalBest.unit, value: value, ordinal: 0
        ) else { return "\(value)" }
        return formattedMetric(metric, units: units, locale: locale)
    }

    private func summaryText(
        series: AthleteProgressSeries,
        data: (values: [Double], xs: [Double])
    ) -> String {
        guard let minValue = data.values.min(), let maxValue = data.values.max() else { return "" }
        return "\(AppText.string("charts.personalBest", language: language)): \(formatted(series, series.personalBest.value))"
            + " · \(formatted(series, minValue)) – \(formatted(series, maxValue))"
    }

    private func accessibilitySummary(series: AthleteProgressSeries, values: [Double]) -> String {
        guard let minValue = values.min(), let maxValue = values.max() else { return "" }
        return "\(seriesLabel(series.seriesKey)), \(values.count), "
            + "\(formatted(series, minValue)), \(formatted(series, maxValue)), "
            + "\(AppText.string("charts.personalBest", language: language)) \(formatted(series, series.personalBest.value))"
    }
}
#endif
