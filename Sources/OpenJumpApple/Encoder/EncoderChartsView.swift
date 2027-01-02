#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

/// Velocity–time chart for one repetition (Canvas, gap-split segments, phase shading).
struct EncoderVelocityChart: View {
    @Environment(\.openJumpTheme) private var theme
    let analysis: EncoderAnalysis
    let repetition: EncoderRepetition
    let accent: Color
    let dataBlue: Color
    var units: UnitProfile = .metric
    var locale: Locale = .current

    var body: some View {
        let built = EncoderTimeSeriesBuilder.build(analysis: analysis, repetition: repetition, kind: .velocity)
        Group {
            switch built {
            case .available(let series):
                Canvas { context, size in
                    draw(series: series, context: &context, size: size)
                }
                .frame(height: 200)
                .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 12))
            case .unavailable:
                Text(verbatim: "—")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func draw(series: RepetitionTimeSeries, context: inout GraphicsContext, size: CGSize) {
        let points = series.points
        guard let last = points.last else { return }
        let xMax = Double(max(last.elapsedPhysical, 1))
        let values = points.map(\.value)
        // Peak label comes from the full series; each segment path is
        // peak-preserving decimated below so marker/vertex count stays bounded.
        var fullPeak: EncoderTimePoint?
        for point in points where fullPeak == nil || point.value > fullPeak!.value {
            fullPeak = point
        }
        let segmentBudget = max(8, 240 / max(series.segments.count, 1))
        let unitSymbol = units.speed == .feetPerSecond ? "ft/s" : "m/s"
        let displayValues = values.map { MeasurementPresentation.speed($0, as: units.speed) }
        let vMin = min(displayValues.min() ?? 0, 0)
        let vMax = max(displayValues.max() ?? 1, 0.1)
        let span = max(vMax - vMin, 0.001)
        let leftPad: CGFloat = 38
        let topPad: CGFloat = 18
        let rightPad: CGFloat = 14
        let bottomPad: CGFloat = 22
        let plot = CGRect(x: leftPad, y: topPad, width: size.width - leftPad - rightPad, height: size.height - topPad - bottomPad)
        func px(_ t: Int64) -> CGFloat { plot.minX + CGFloat(Double(t) / xMax) * plot.width }
        func py(_ v: Double) -> CGFloat { plot.maxY - CGFloat((v - vMin) / span) * plot.height }

        // Zero velocity baseline
        var zero = Path()
        zero.move(to: CGPoint(x: plot.minX, y: py(0)))
        zero.addLine(to: CGPoint(x: plot.maxX, y: py(0)))
        context.stroke(zero, with: .color(.secondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        for band in series.phaseBands {
            let rect = CGRect(
                x: px(band.startElapsedPhysical), y: plot.minY,
                width: max(px(band.endElapsedPhysical) - px(band.startElapsedPhysical), 0),
                height: plot.height
            )
            context.fill(Path(rect), with: .color(band.phase == .eccentric ? dataBlue.opacity(0.11) : accent.opacity(0.11)))
        }

        var axes = Path()
        axes.move(to: CGPoint(x: plot.minX, y: plot.maxY))
        axes.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
        axes.move(to: CGPoint(x: plot.minX, y: plot.maxY))
        axes.addLine(to: CGPoint(x: plot.minX, y: plot.minY))
        context.stroke(axes, with: .color(.secondary.opacity(0.6)), lineWidth: 1)

        for segment in series.segments {
            let indices = ChartDownsampler.selectedIndices(
                xs: segment.points.map { Double($0.elapsedPhysical) },
                ys: segment.points.map(\.value),
                maxPoints: segmentBudget
            )
            guard !indices.isEmpty else { continue }
            var path = Path()
            for (i, index) in indices.enumerated() {
                let point = segment.points[index]
                let dv = MeasurementPresentation.speed(point.value, as: units.speed)
                let p = CGPoint(x: px(point.elapsedPhysical), y: py(dv))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            context.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }

        if let peak = fullPeak, peak.value > 0 {
            let peakDisplay = MeasurementPresentation.speed(peak.value, as: units.speed)
            let pt = CGPoint(x: px(peak.elapsedPhysical), y: py(peakDisplay))
            context.fill(Path(ellipseIn: CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)), with: .color(accent))
            let labelX = min(max(pt.x, plot.minX + 28), plot.maxX - 28)
            let labelY = max(pt.y - 11, 9)
            let peakStr = "\(EncoderParse.format(peakDisplay, locale: locale, decimals: 2)) \(unitSymbol)"
            context.draw(
                Text(verbatim: peakStr)
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundColor(accent),
                at: CGPoint(x: labelX, y: labelY),
                anchor: .center
            )
        }

        // Subtle axis labels
        let axisFont = Font.system(size: 10).monospacedDigit()
        context.draw(
            Text(verbatim: "0").font(axisFont).foregroundColor(.secondary),
            at: CGPoint(x: plot.minX - 4, y: py(0)),
            anchor: .trailing
        )
        context.draw(
            Text(verbatim: EncoderParse.format(vMax, locale: locale, decimals: 1)).font(axisFont).foregroundColor(.secondary),
            at: CGPoint(x: plot.minX - 4, y: plot.minY + 4),
            anchor: .trailing
        )
        context.draw(
            Text(verbatim: "0 s").font(axisFont).foregroundColor(.secondary),
            at: CGPoint(x: plot.minX, y: plot.maxY + 4),
            anchor: .topLeading
        )
        context.draw(
            Text(verbatim: "\(EncoderParse.format(xMax / 1_000_000.0, locale: locale, decimals: 2)) s").font(axisFont).foregroundColor(.secondary),
            at: CGPoint(x: plot.maxX, y: plot.maxY + 4),
            anchor: .topTrailing
        )
    }
}

/// Phase-colored 2D bar-path (X–Y) trajectory chart using `TrajectoryMetrics`.
struct EncoderBarPathChart: View {
    @Environment(\.openJumpTheme) private var theme
    let metrics: TrajectoryMetrics
    let locale: Locale
    let accent: Color
    let dataBlue: Color
    var units: UnitProfile = .metric

    var body: some View {
        Canvas { context, size in
            let allPoints = metrics.segments.flatMap(\.points)
            guard !allPoints.isEmpty else { return }
            let xs = allPoints.map(\.x)
            let ys = allPoints.map(\.y)
            let minX = min(xs.min() ?? 0, metrics.referencePlumbX)
            let maxX = max(xs.max() ?? 0, metrics.referencePlumbX)
            let minY = ys.min() ?? 0
            let maxY = ys.max() ?? 0
            let pad: CGFloat = 20
            let plot = CGRect(x: pad, y: pad, width: max(size.width - pad * 2, 1), height: max(size.height - pad * 2, 1))
            let spanX = max(maxX - minX, 0.15)
            let spanY = max(maxY - minY, 0.15)
            let scale = min(Double(plot.width) / spanX, Double(plot.height) / spanY)
            let midX = (minX + maxX) * 0.5
            let midY = (minY + maxY) * 0.5
            func project(_ pt: MetricPoint) -> CGPoint {
                CGPoint(
                    x: plot.midX + CGFloat((pt.x - midX) * scale),
                    y: plot.midY - CGFloat((pt.y - midY) * scale)
                )
            }

            // Plumb line through start X
            let refX = project(MetricPoint(x: metrics.referencePlumbX, y: midY)).x
            var guide = Path()
            guide.move(to: CGPoint(x: refX, y: plot.minY))
            guide.addLine(to: CGPoint(x: refX, y: plot.maxY))
            context.stroke(guide, with: .color(.secondary.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

            for segment in metrics.segments {
                guard segment.points.count >= 2 else { continue }
                var path = Path()
                for (i, pt) in segment.points.enumerated() {
                    let p = project(pt)
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                let strokeColor: Color = {
                    switch segment.phase {
                    case .eccentric: return dataBlue
                    case .concentric: return accent
                    case .other: return .secondary
                    }
                }()
                context.stroke(path, with: .color(strokeColor), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
            }

            if let first = metrics.startPoint {
                let p = project(first)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(dataBlue))
            }
            if let last = metrics.endPoint {
                let p = project(last)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(accent))
            }

            // Subtle top-left phase legend
            context.fill(Path(ellipseIn: CGRect(x: 12, y: 12, width: 7, height: 7)), with: .color(dataBlue))
            context.draw(
                Text(verbatim: "↓").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary),
                at: CGPoint(x: 22, y: 15.5),
                anchor: .leading
            )
            context.fill(Path(ellipseIn: CGRect(x: 36, y: 12, width: 7, height: 7)), with: .color(accent))
            context.draw(
                Text(verbatim: "↑").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary),
                at: CGPoint(x: 46, y: 15.5),
                anchor: .leading
            )

            // Vertical span in bottom-left
            if maxY > minY {
                context.draw(
                    Text(verbatim: formattedEncoderDisplacement(maxY - minY, unit: units.encoderDisplacement, locale: locale).combined)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundColor(.secondary),
                    at: CGPoint(x: 12, y: size.height - 10),
                    anchor: .bottomLeading
                )
            }
        }
        .frame(height: 200)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Load–velocity chart: points + regression line (Canvas).
struct EncoderLvpChart: View {
    @Environment(\.openJumpTheme) private var theme
    let valid: LvpComputationResult.Valid
    let accent: Color
    let dataBlue: Color

    var body: some View {
        Canvas { context, size in
            let pad: CGFloat = 30
            let plot = CGRect(x: pad, y: 12, width: size.width - pad - 12, height: size.height - pad - 12)
            let xMax = max(valid.points.map(\.externalLoadKg).max() ?? 0, valid.estimatedExternal1RmKg, 1)
            let yMax = max(valid.points.map(\.bestMcvMps).max() ?? 0, valid.externalInterceptV0Mps, 0.001)
            func px(_ load: Double) -> CGFloat { plot.minX + CGFloat(load / xMax) * plot.width }
            func py(_ v: Double) -> CGFloat { plot.maxY - CGFloat(v / yMax) * plot.height }
            var axes = Path()
            axes.move(to: CGPoint(x: plot.minX, y: plot.maxY))
            axes.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            axes.move(to: CGPoint(x: plot.minX, y: plot.maxY))
            axes.addLine(to: CGPoint(x: plot.minX, y: plot.minY))
            context.stroke(axes, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
            var line = Path()
            line.move(to: CGPoint(x: px(0), y: py(valid.externalInterceptV0Mps)))
            line.addLine(to: CGPoint(x: px(valid.estimatedExternal1RmKg), y: py(valid.mvtMps)))
            context.stroke(line, with: .color(dataBlue), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            for point in valid.points {
                let center = CGPoint(x: px(point.externalLoadKg), y: py(point.bestMcvMps))
                let dot = Path(ellipseIn: CGRect(x: center.x - 5.5, y: center.y - 5.5, width: 11, height: 11))
                context.fill(dot, with: .color(accent))
            }
        }
        .frame(height: 200)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Share PNG button (CoreGraphics card with brand logo, key metrics & per-rep MCV bars).
struct EncoderShareButton: View {
    @ObservedObject var state: AppState
    let analysis: EncoderAnalysis
    let session: SavedEncoderSession?
    @Environment(\.colorScheme) private var colorScheme
    @State private var sharedFile: ShareCardSheet.SharedPNGFile?
    @State private var tempFileURL: URL?

    private var language: AppLanguage { state.preferences.language }

    var body: some View {
        Button {
            exportAndShare()
        } label: {
            Label(AppText.string("share.exportPNG", language: language), systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("encoder.share")
        .sheet(item: $sharedFile, onDismiss: { cleanup() }) { file in
            ShareActivityView(items: [file.url])
        }
        .onDisappear { cleanup() }
    }

    private func exportAndShare() {
        let ownerID = session?.ownerID ?? state.preferences.selectedAthleteID
        let athleteName = ownerID.flatMap { id in state.athletes.first(where: { $0.id == id })?.name }
            ?? state.athletes.first(where: { $0.archivedAt == nil })?.name
        guard let image = EncoderShareCardRenderer.render(
            analysis: analysis,
            athleteName: athleteName,
            date: session?.recordedAt,
            dark: colorScheme == .dark,
            colorblindMode: state.preferences.colorblindMode,
            language: language, locale: state.preferences.effectiveLocale,
            units: state.preferences.units
        ), let data = image.pngData() else { return }
        cleanup()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-encoder-share-\(UUID().uuidString).png")
        do {
            try data.write(to: url, options: [.atomic])
            tempFileURL = url
            sharedFile = ShareCardSheet.SharedPNGFile(url: url)
        } catch {
            // Fail closed.
        }
    }

    private func cleanup() {
        if let tempFileURL {
            try? FileManager.default.removeItem(at: tempFileURL)
            self.tempFileURL = nil
        }
    }
}

enum EncoderShareCardRenderer {
    static func render(
        analysis: EncoderAnalysis,
        athleteName: String?,
        date: Date? = nil,
        format: ShareCardFormat = .post4x5,
        dark: Bool,
        colorblindMode: Bool,
        language: AppLanguage,
        locale: Locale,
        units: UnitProfile = .metric
    ) -> UIImage? {
        let size = format.size
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: rendererFormat)
        let theme = OpenJumpThemeColors.resolve(colorScheme: dark ? .dark : .light, colorblindMode: colorblindMode)
        let bgTop = dark
            ? UIColor(red: 0.055, green: 0.08, blue: 0.095, alpha: 1)
            : UIColor(red: 0.985, green: 0.988, blue: 0.98, alpha: 1)
        let bgBottom = dark
            ? UIColor(red: 0.03, green: 0.045, blue: 0.06, alpha: 1)
            : UIColor(red: 0.94, green: 0.955, blue: 0.95, alpha: 1)
        let cardSurface = dark
            ? UIColor(red: 0.10, green: 0.14, blue: 0.16, alpha: 0.92)
            : UIColor.white.withAlphaComponent(0.94)
        let cardBorder = dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor(red: 0.08, green: 0.12, blue: 0.14, alpha: 0.09)
        let primaryText = dark
            ? UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1)
            : UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1)
        let secondaryText = dark
            ? UIColor(red: 0.65, green: 0.72, blue: 0.76, alpha: 1)
            : UIColor(red: 0.35, green: 0.40, blue: 0.45, alpha: 1)
        let accent = UIColor(theme.primary)
        let warning = UIColor(theme.warning)
        let speedUnit = units.speed == .feetPerSecond ? "ft/s" : "m/s"
        let insights = EncoderSummaryInsights.summarize(analysis)

        // Build up to 4 symmetric KPI tiles (3 on 1:1 / 4:5, up to 4 on 9:16).
        let maxKpis = format == .story9x16 ? 4 : 3
        let repKpi = (
            label: AppText.string("encoder.repetitions", language: language),
            value: "\(insights.validCount)/\(insights.totalCount)",
            tint: primaryText
        )
        var optionalKpis: [(label: String, value: String, tint: UIColor)] = []
        if let loss = insights.setVelocityLossPercent {
            let lossTint: UIColor = (insights.velocityLossSeverity == .moderate || insights.velocityLossSeverity == .high)
                ? warning
                : primaryText
            optionalKpis.append((
                label: AppText.string("encoder.velocityLoss", language: language),
                value: "\(fmt(loss, locale, 1)) %",
                tint: lossTint
            ))
        }
        if let mean = insights.meanMcvMps, insights.validCount > 1 {
            optionalKpis.append((
                label: AppText.string("encoder.meanMcv", language: language),
                value: EncoderParse.formatSpeed(mean, units: units, locale: locale),
                tint: primaryText
            ))
        }
        if let peak = insights.bestPeakVelocityMps {
            optionalKpis.append((
                label: AppText.string("encoder.peakVelocity", language: language),
                value: EncoderParse.formatSpeed(peak, units: units, locale: locale),
                tint: primaryText
            ))
        }
        if let rom = insights.meanRomM {
            optionalKpis.append((
                label: AppText.string("encoder.rom", language: language),
                value: formattedEncoderDisplacement(rom, unit: units.encoderDisplacement, locale: locale).combined,
                tint: primaryText
            ))
        }
        var kpis = Array(optionalKpis.prefix(max(maxKpis - 1, 0)))
        kpis.append(repKpi)

        let repBars = analysis.repetitions.compactMap { rep -> (ordinal: Int, mcv: Double, isBest: Bool)? in
            guard let mcv = rep.metric(.mcv)?.value, mcv.isFinite, mcv > 0 else { return nil }
            return (rep.ordinal, mcv, rep.ordinal == insights.bestRepOrdinal)
        }
        let shownBars = Array(repBars.prefix(12))
        let layout = EncoderShareCardLayout.compute(
            width: Double(size.width),
            height: Double(size.height),
            kpiCount: kpis.count,
            repValues: shownBars.map(\.mcv)
        )

        return renderer.image { context in
            let cg = context.cgContext
            let width = size.width
            let height = size.height
            let margin = CGFloat(layout.margin)
            let centerX = width * 0.5

            // Subtle vertical gradient backdrop
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [bgTop.cgColor, bgBottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: 0, y: height),
                    options: []
                )
            } else {
                cg.setFillColor(bgTop.cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
            }

            // Crisp top accent bar + centered brand lockup
            cg.setFillColor(accent.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: width, height: CGFloat(layout.topBarHeight)))
            drawCenteredBrandLockup(
                in: cg,
                width: width,
                centerY: CGFloat(layout.brandCenterY),
                logoSide: width * 0.062,
                fontSize: width * 0.048,
                color: accent
            )

            // Exercise title + athlete / load / date subtitle
            let exTitle = encoderExerciseName(analysis.setup.exercise, language: language)
            let titleFont = fittedFont(
                exTitle,
                maxWidth: CGFloat(layout.contentWidth),
                base: width * 0.050,
                min: width * 0.030,
                weight: .bold
            )
            drawCentered(
                exTitle,
                font: titleFont,
                color: primaryText,
                centerX: centerX,
                centerY: CGFloat(layout.titleCenterY),
                maxWidth: CGFloat(layout.contentWidth),
                in: cg
            )

            let formattedDate = date?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
            let subtitleParts = [
                (athleteName?.isEmpty == false ? athleteName : nil),
                EncoderParse.formatLoad(analysis.setup.loadKg, units: units, locale: locale),
                formattedDate,
            ].compactMap { $0 }
            if !subtitleParts.isEmpty {
                let subtitle = subtitleParts.joined(separator: " · ")
                let subFont = fittedFont(
                    subtitle,
                    maxWidth: CGFloat(layout.contentWidth),
                    base: width * 0.032,
                    min: width * 0.022,
                    weight: .medium
                )
                drawCentered(
                    subtitle,
                    font: subFont,
                    color: secondaryText,
                    centerX: centerX,
                    centerY: CGFloat(layout.subtitleCenterY),
                    maxWidth: CGFloat(layout.contentWidth),
                    in: cg
                )
            }

            // Hero MCV card (clipped top accent highlight + single centered value+unit lockup)
            let heroRect = cgRect(layout.heroRect)
            let heroPath = UIBezierPath(roundedRect: heroRect, cornerRadius: 28)
            cg.saveGState()
            cg.setFillColor(cardSurface.cgColor)
            cg.addPath(heroPath.cgPath)
            cg.fillPath()
            heroPath.addClip()
            cg.setFillColor(accent.withAlphaComponent(dark ? 0.85 : 0.9).cgColor)
            cg.fill(CGRect(x: heroRect.minX, y: heroRect.minY, width: heroRect.width, height: 6))
            cg.restoreGState()
            cg.setStrokeColor(accent.withAlphaComponent(0.32).cgColor)
            cg.setLineWidth(1.5)
            cg.addPath(heroPath.cgPath)
            cg.strokePath()

            let heroLabelKey = insights.totalCount == 1 ? "encoder.repMcv" : "encoder.bestMcv"
            drawCentered(
                AppText.string(heroLabelKey, language: language).uppercased(),
                font: .systemFont(ofSize: width * 0.025, weight: .bold),
                color: secondaryText,
                centerX: heroRect.midX,
                centerY: heroRect.minY + heroRect.height * 0.28,
                maxWidth: heroRect.width * 0.88,
                in: cg
            )

            if let best = insights.bestMcvMps {
                let valueStr = fmt(MeasurementPresentation.speed(best, as: units.speed), locale, 2)
                let heroAttr = fittedHeroAttributed(
                    value: valueStr,
                    unit: " \(speedUnit)",
                    maxWidth: heroRect.width * 0.88,
                    baseSize: min(heroRect.height * 0.44, width * 0.112),
                    minSize: width * 0.052,
                    valueColor: primaryText,
                    unitColor: accent
                )
                let heroSize = heroAttr.size()
                heroAttr.draw(at: CGPoint(
                    x: heroRect.midX - heroSize.width * 0.5,
                    y: heroRect.minY + heroRect.height * 0.62 - heroSize.height * 0.5
                ))
            } else {
                drawCentered(
                    "—",
                    font: .systemFont(ofSize: min(heroRect.height * 0.42, width * 0.10), weight: .bold),
                    color: secondaryText,
                    centerX: heroRect.midX,
                    centerY: heroRect.minY + heroRect.height * 0.62,
                    maxWidth: heroRect.width * 0.88,
                    in: cg
                )
            }

            // Symmetric KPI grid
            for (index, kpi) in kpis.enumerated() where layout.kpiRects.indices.contains(index) {
                let tileRect = cgRect(layout.kpiRects[index])
                let tilePath = UIBezierPath(roundedRect: tileRect, cornerRadius: 22)
                cg.setFillColor(cardSurface.cgColor)
                cg.addPath(tilePath.cgPath)
                cg.fillPath()
                cg.setStrokeColor(cardBorder.cgColor)
                cg.setLineWidth(1.2)
                cg.addPath(tilePath.cgPath)
                cg.strokePath()

                let valueFont = fittedFont(
                    kpi.value,
                    maxWidth: tileRect.width * 0.86,
                    base: min(tileRect.height * 0.34, width * 0.044),
                    min: width * 0.024,
                    weight: .bold
                )
                drawCentered(
                    kpi.value,
                    font: valueFont,
                    color: kpi.tint,
                    centerX: tileRect.midX,
                    centerY: tileRect.minY + tileRect.height * 0.39,
                    maxWidth: tileRect.width * 0.88,
                    in: cg
                )
                let labelText = kpi.label.uppercased()
                let labelFont = fittedFont(
                    labelText,
                    maxWidth: tileRect.width * 0.86,
                    base: width * 0.020,
                    min: width * 0.014,
                    weight: .semibold
                )
                drawCentered(
                    labelText,
                    font: labelFont,
                    color: secondaryText,
                    centerX: tileRect.midX,
                    centerY: tileRect.minY + tileRect.height * 0.72,
                    maxWidth: tileRect.width * 0.88,
                    in: cg
                )
            }

            // Centered repetition bar chart card
            if let chartLayoutRect = layout.chartRect {
                let chartRect = cgRect(chartLayoutRect)
                let chartPath = UIBezierPath(roundedRect: chartRect, cornerRadius: 24)
                cg.setFillColor(cardSurface.cgColor)
                cg.addPath(chartPath.cgPath)
                cg.fillPath()
                cg.setStrokeColor(cardBorder.cgColor)
                cg.setLineWidth(1.2)
                cg.addPath(chartPath.cgPath)
                cg.strokePath()

                let headerY = CGFloat(layout.chartHeaderCenterY)
                let headerPadX = chartRect.width * 0.055
                let leftHeader = "\(AppText.string("encoder.repetitions", language: language).uppercased()) · \(speedUnit)"
                let leftAttr = NSAttributedString(
                    string: leftHeader,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: width * 0.020, weight: .bold),
                        .foregroundColor: secondaryText,
                    ]
                )
                let leftSize = leftAttr.size()
                leftAttr.draw(at: CGPoint(x: chartRect.minX + headerPadX, y: headerY - leftSize.height * 0.5))

                let maxMcv = max(shownBars.map(\.mcv).max() ?? 1.0, 1e-6)
                let baselineY = CGFloat(layout.chartBaselineY)
                let plotTopY = CGFloat(layout.chartPlotTopY)
                let maxBarH = max(baselineY - plotTopY, 1)

                // Mean reference line + top-right legend when >= 2 reps
                if let mean = insights.meanMcvMps, mean.isFinite, mean > 0, shownBars.count >= 2 {
                    let meanText = fmt(MeasurementPresentation.speed(mean, as: units.speed), locale, 2) + " " + speedUnit
                    let meanAttr = NSAttributedString(
                        string: meanText,
                        attributes: [
                            .font: UIFont.systemFont(ofSize: width * 0.020, weight: .semibold),
                            .foregroundColor: secondaryText,
                        ]
                    )
                    let meanSize = meanAttr.size()
                    let textX = chartRect.maxX - headerPadX - meanSize.width
                    meanAttr.draw(at: CGPoint(x: textX, y: headerY - meanSize.height * 0.5))

                    let dashEndX = textX - 10
                    let dashStartX = dashEndX - 24
                    cg.saveGState()
                    cg.setStrokeColor(secondaryText.withAlphaComponent(0.65).cgColor)
                    cg.setLineWidth(2)
                    cg.setLineDash(phase: 0, lengths: [5, 4])
                    cg.move(to: CGPoint(x: dashStartX, y: headerY))
                    cg.addLine(to: CGPoint(x: dashEndX, y: headerY))
                    cg.strokePath()
                    cg.restoreGState()

                    let meanFrac = CGFloat(min(max(mean / maxMcv, 0), 1))
                    let meanY = baselineY - meanFrac * maxBarH
                    cg.saveGState()
                    cg.setStrokeColor(secondaryText.withAlphaComponent(0.35).cgColor)
                    cg.setLineWidth(1.5)
                    cg.setLineDash(phase: 0, lengths: [7, 6])
                    cg.move(to: CGPoint(x: chartRect.minX + headerPadX, y: meanY))
                    cg.addLine(to: CGPoint(x: chartRect.maxX - headerPadX, y: meanY))
                    cg.strokePath()
                    cg.restoreGState()
                }

                // Subtle horizontal baseline
                cg.saveGState()
                cg.setStrokeColor(secondaryText.withAlphaComponent(0.24).cgColor)
                cg.setLineWidth(1.5)
                cg.move(to: CGPoint(x: chartRect.minX + headerPadX, y: baselineY))
                cg.addLine(to: CGPoint(x: chartRect.maxX - headerPadX, y: baselineY))
                cg.strokePath()
                cg.restoreGState()

                let slotW = CGFloat(layout.barSlotWidth)
                for (index, bar) in shownBars.enumerated() where layout.barRects.indices.contains(index) {
                    let barRect = cgRect(layout.barRects[index])
                    let frac = bar.mcv / maxMcv
                    let fill: UIColor = bar.isBest
                        ? accent
                        : (frac < 0.80 ? warning.withAlphaComponent(0.84) : accent.withAlphaComponent(dark ? 0.52 : 0.48))
                    let cornerRadius = min(10, barRect.width * 0.28)
                    let barPath = UIBezierPath(
                        roundedRect: barRect,
                        byRoundingCorners: [.topLeft, .topRight],
                        cornerRadii: CGSize(width: cornerRadius, height: cornerRadius)
                    )
                    cg.setFillColor(fill.cgColor)
                    cg.addPath(barPath.cgPath)
                    cg.fillPath()

                    if layout.showBarValues || bar.isBest {
                        let vText = fmt(MeasurementPresentation.speed(bar.mcv, as: units.speed), locale, 2)
                        let vFont = fittedFont(
                            vText,
                            maxWidth: slotW * 0.94,
                            base: width * 0.021,
                            min: width * 0.015,
                            weight: bar.isBest ? .bold : .semibold
                        )
                        drawCentered(
                            vText,
                            font: vFont,
                            color: bar.isBest ? accent : primaryText,
                            centerX: barRect.midX,
                            centerY: barRect.minY - chartRect.height * 0.055,
                            maxWidth: slotW * 0.94,
                            in: cg
                        )
                    }

                    drawCentered(
                        "#\(bar.ordinal + 1)",
                        font: .systemFont(ofSize: width * 0.021, weight: bar.isBest ? .bold : .semibold),
                        color: bar.isBest ? accent : secondaryText,
                        centerX: barRect.midX,
                        centerY: baselineY + chartRect.height * 0.072,
                        maxWidth: slotW * 0.94,
                        in: cg
                    )
                }
            }

            // Hairline footer divider + centered brand lockup
            let footerY = CGFloat(layout.footerDividerY)
            cg.setStrokeColor(cardBorder.cgColor)
            cg.setLineWidth(1)
            cg.move(to: CGPoint(x: margin, y: footerY))
            cg.addLine(to: CGPoint(x: width - margin, y: footerY))
            cg.strokePath()
            drawCenteredBrandLockup(
                in: cg,
                width: width,
                centerY: CGFloat(layout.footerBrandCenterY),
                logoSide: width * 0.042,
                fontSize: width * 0.031,
                color: secondaryText
            )
        }
    }

    private static func cgRect(_ rect: EncoderShareRect) -> CGRect {
        CGRect(x: CGFloat(rect.x), y: CGFloat(rect.y), width: CGFloat(rect.width), height: CGFloat(rect.height))
    }

    private static func fmt(_ v: Double, _ locale: Locale, _ decimals: Int) -> String {
        EncoderParse.format(v, locale: locale, decimals: decimals)
    }

    private static func fittedHeroAttributed(
        value: String,
        unit: String,
        maxWidth: CGFloat,
        baseSize: CGFloat,
        minSize: CGFloat,
        valueColor: UIColor,
        unitColor: UIColor
    ) -> NSAttributedString {
        var size = baseSize
        func makeAttr(_ pt: CGFloat) -> NSAttributedString {
            let result = NSMutableAttributedString(
                string: value,
                attributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: pt, weight: .bold),
                    .foregroundColor: valueColor,
                ]
            )
            result.append(NSAttributedString(
                string: unit,
                attributes: [
                    .font: UIFont.systemFont(ofSize: pt * 0.44, weight: .semibold),
                    .foregroundColor: unitColor,
                ]
            ))
            return result
        }
        var attr = makeAttr(size)
        while size > minSize, attr.size().width > maxWidth {
            size -= 1.0
            attr = makeAttr(size)
        }
        return attr
    }

    private static func fittedFont(_ text: String, maxWidth: CGFloat, base: CGFloat, min minSize: CGFloat, weight: UIFont.Weight) -> UIFont {
        var size = base
        while size > minSize, (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width > maxWidth {
            size -= 1.0
        }
        return .systemFont(ofSize: max(size, minSize), weight: weight)
    }

    private static func drawCentered(
        _ text: String,
        font: UIFont,
        color: UIColor,
        centerX: CGFloat,
        centerY: CGFloat,
        maxWidth: CGFloat,
        in cg: CGContext
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]
        )
        let bounds = attributed.boundingRect(
            with: CGSize(width: max(maxWidth, 1), height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        attributed.draw(in: CGRect(
            x: centerX - bounds.width * 0.5,
            y: centerY - bounds.height * 0.5,
            width: bounds.width,
            height: bounds.height
        ))
    }
}

/// Interactive per-repetition MCV bar chart matching Android v1.6 `EncoderMcvChart`.
struct EncoderMcvBarChart: View {
    let analysis: EncoderAnalysis
    let insights: EncoderSetInsights
    let accent: Color
    let warningColor: Color
    let errorColor: Color
    let locale: Locale
    var units: UnitProfile = .metric
    let onSelectRep: (Int) -> Void

    private struct BarItem: Identifiable {
        let id: Int
        let ordinal: Int
        let mcv: Double
        let quality: RepetitionQuality
        let isBest: Bool
    }

    var body: some View {
        let items: [BarItem] = analysis.repetitions.compactMap { rep in
            let raw = rep.metric(.mcv)?.value ?? 0
            let value = (raw.isFinite && raw > 0) ? raw : 0
            return BarItem(
                id: rep.ordinal,
                ordinal: rep.ordinal,
                mcv: value,
                quality: rep.quality,
                isBest: rep.ordinal == insights.bestRepOrdinal
            )
        }
        if !items.isEmpty {
            let maxVal = max(items.map(\.mcv).max() ?? 0.5, insights.meanMcvMps ?? 0.0, 0.15)
            let headroomMax = maxVal * 1.18
            let chartHeight: CGFloat = 132

            let content = GeometryReader { geo in
                let totalW = max(geo.size.width, 1)
                ZStack(alignment: .bottomLeading) {
                    if let mean = insights.meanMcvMps, mean > 0 {
                        let frac = CGFloat(min(max(mean / headroomMax, 0), 1))
                        let y = 18 + chartHeight - frac * chartHeight
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: totalW, y: y))
                        }
                        .stroke(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }

                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(items) { item in
                            let frac = CGFloat(min(max(item.mcv / headroomMax, 0), 1))
                            let barH = item.mcv > 0 ? max(frac * chartHeight, 8) : 4
                            let fill: Color = {
                                if item.isBest { return accent }
                                switch item.quality {
                                case .valid: return accent.opacity(0.52)
                                case .uncertain: return warningColor.opacity(0.65)
                                case .invalid: return errorColor.opacity(0.45)
                                }
                            }()
                            Button {
                                onSelectRep(item.ordinal)
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack(alignment: .top) {
                                        Color.clear.frame(height: chartHeight + 18)
                                        VStack(spacing: 2) {
                                            Spacer(minLength: 0)
                                            if item.isBest && item.mcv > 0 {
                                                Text(verbatim: EncoderParse.format(MeasurementPresentation.speed(item.mcv, as: units.speed), locale: locale, decimals: 2))
                                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                    .foregroundStyle(accent)
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.75)
                                            }
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(fill)
                                                .frame(maxWidth: 34)
                                                .frame(height: barH)
                                        }
                                        .frame(height: chartHeight + 18)
                                    }
                                    Text(verbatim: "#\(item.ordinal + 1)")
                                        .font(.system(size: 10, weight: item.isBest ? .bold : .medium).monospacedDigit())
                                        .foregroundStyle(item.isBest ? accent : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("encoder.mcvBar.\(item.ordinal)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .bottom)
                }
            }
            .frame(height: chartHeight + 36)

            if items.count > 10 {
                ScrollView(.horizontal, showsIndicators: false) {
                    content.frame(width: CGFloat(items.count) * 42)
                }
            } else {
                content
            }
        }
    }
}

/// Time segment representing one repetition on the synchronized video timeline.
struct EncoderTimelineRepSegment: Identifiable, Equatable {
    let id: Int
    let ordinal: Int
    let startPtsUs: Int64
    let endPtsUs: Int64
    let quality: RepetitionQuality
}
#endif
