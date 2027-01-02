#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

/// Reconstructs the fitted `FvpProfileResult` (including optimal slope and
/// imbalance) and condition points from a persisted `SavedFvpAssessment`.
/// Single source of truth shared by `FvpDetailView`, `FvpShareSheet`, and
/// `HistoryViews`.
func fvpReconstructProfileAndPoints(
    for assessment: SavedFvpAssessment
) -> (profile: FvpProfileResult, points: [FvpConditionPoint]) {
    var sfvOpt: Double?
    var imbalance: Double?
    if let pmax = assessment.pmaxW, assessment.sfvNsPerM > 0, !assessment.conditions.isEmpty {
        let meanPushOff = assessment.conditions.reduce(0.0) { $0 + $1.pushOffM } / Double(assessment.conditions.count)
        if let candidate = fvpOptimalSlopeNsPerM(pmaxW: pmax, bodyMassKg: assessment.bodyMassKg, pushOffM: meanPushOff) {
            sfvOpt = candidate
            imbalance = (assessment.sfvNsPerM - candidate) / candidate * 100.0
        }
    }
    let profile = FvpProfileResult(
        f0N: assessment.f0N,
        slopeFv: assessment.slopeFv,
        sfvNsPerM: assessment.sfvNsPerM,
        v0Mps: assessment.v0Mps,
        pmaxW: assessment.pmaxW,
        r2: assessment.r2,
        n: assessment.conditionCount,
        vMinMps: assessment.vMinMps,
        vMaxMps: assessment.vMaxMps,
        fMinN: assessment.fMinN,
        fMaxN: assessment.fMaxN,
        f0RelNPerKg: assessment.f0RelNPerKg,
        pmaxRelWPerKg: assessment.pmaxRelWPerKg,
        warnings: assessment.warnings,
        sfvOptNsPerM: sfvOpt,
        fvImbalancePercent: imbalance
    )
    let points: [FvpConditionPoint] = assessment.conditions.compactMap { condition in
        (try? fvpJumpPoint(
            massKg: condition.totalMassKg,
            heightM: condition.selectedHeightM,
            pushOffM: condition.pushOffM
        )).map { r in
            FvpConditionPoint(
                conditionID: condition.conditionKey,
                totalMassKg: condition.totalMassKg,
                heightM: condition.selectedHeightM,
                pushOffM: condition.pushOffM,
                forceN: r.forceN,
                velocityMps: r.velocityMps,
                powerW: r.powerW
            )
        }
    }
    return (profile, points)
}

/// Unified FVP share sheet matching `EncoderShareSheet` and
/// `MobilityShareCardSheet`: live preview, 4:5 / 9:16 / 1:1 format picker,
/// light / dark theme picker, and atomic temp-file PNG export with cleanup.
struct FvpShareSheet: View {
    let profile: FvpProfileResult
    let points: [FvpConditionPoint]
    let bodyMassKg: Double
    let fvpProtocol: FvpProtocol?
    let pushOffM: Double?
    let date: Date?
    let athleteName: String?
    let language: AppLanguage
    let locale: Locale
    let colorblindMode: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openJumpTheme) private var theme

    @State private var format: ShareCardFormat = .post4x5
    @State private var lightTheme = true
    @State private var didAppear = false
    @State private var renderedImage: UIImage?
    @State private var sharedFile: ShareCardSheet.SharedPNGFile?
    @State private var tempFileURL: URL?

    init(
        profile: FvpProfileResult,
        points: [FvpConditionPoint],
        bodyMassKg: Double,
        fvpProtocol: FvpProtocol? = nil,
        pushOffM: Double? = nil,
        date: Date? = nil,
        athleteName: String?,
        language: AppLanguage,
        locale: Locale,
        colorblindMode: Bool
    ) {
        self.profile = profile
        self.points = points
        self.bodyMassKg = bodyMassKg
        self.fvpProtocol = fvpProtocol
        self.pushOffM = pushOffM
        self.date = date
        self.athleteName = athleteName
        self.language = language
        self.locale = locale
        self.colorblindMode = colorblindMode
    }

    init(
        assessment: SavedFvpAssessment,
        athleteName: String?,
        language: AppLanguage,
        locale: Locale,
        colorblindMode: Bool
    ) {
        let reconstructed = fvpReconstructProfileAndPoints(for: assessment)
        self.init(
            profile: reconstructed.profile,
            points: reconstructed.points,
            bodyMassKg: assessment.bodyMassKg,
            fvpProtocol: assessment.fvpProtocol,
            pushOffM: assessment.pushOffM,
            date: assessment.recordedAt,
            athleteName: athleteName,
            language: language,
            locale: locale,
            colorblindMode: colorblindMode
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let renderedImage {
                        HStack {
                            Spacer(minLength: 0)
                            Image(uiImage: renderedImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 420)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                                .accessibilityLabel(AppText.string("share.title", language: language))
                                .accessibilityIdentifier("fvp.share.preview")
                            Spacer(minLength: 0)
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 220)
                    }

                    Picker(AppText.string("share.format", language: language), selection: $format) {
                        ForEach(ShareCardFormat.allCases) { item in
                            Text(verbatim: item.label).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("fvp.share.format")

                    Picker(AppText.string("share.theme", language: language), selection: $lightTheme) {
                        Text(AppText.string("settings.light", language: language)).tag(true)
                        Text(AppText.string("settings.dark", language: language)).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("fvp.share.theme")

                    Button {
                        exportAndSharePNG()
                    } label: {
                        Label(AppText.string("share.exportPNG", language: language), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.primary)
                    .foregroundStyle(theme.onPrimary)
                    .disabled(renderedImage == nil)
                    .accessibilityIdentifier("fvp.share.export")
                }
                .padding()
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("share.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .accessibilityIdentifier("fvp.share.close")
                }
            }
            .onAppear {
                if !didAppear {
                    lightTheme = colorScheme != .dark
                    didAppear = true
                    updatePreview()
                }
            }
            .onDisappear { cleanupTempFile() }
            .onChange(of: format) { _ in updatePreview() }
            .onChange(of: lightTheme) { _ in updatePreview() }
            .onChange(of: colorblindMode) { _ in updatePreview() }
            .sheet(item: $sharedFile, onDismiss: { cleanupTempFile() }) { file in
                ShareActivityView(items: [file.url])
            }
        }
    }

    private func updatePreview() {
        renderedImage = FvpShareCardRenderer.render(
            profile: profile,
            points: points,
            bodyMassKg: bodyMassKg,
            athleteName: athleteName,
            format: format,
            dark: !lightTheme,
            colorblindMode: colorblindMode,
            language: language,
            locale: locale,
            fvpProtocol: fvpProtocol,
            pushOffM: pushOffM,
            date: date
        )
    }

    private func exportAndSharePNG() {
        guard let renderedImage, let data = renderedImage.pngData() else { return }
        cleanupTempFile()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-fvp-share-\(UUID().uuidString).png")
        do {
            try data.write(to: url, options: [.atomic])
            tempFileURL = url
            sharedFile = ShareCardSheet.SharedPNGFile(url: url)
        } catch {
            // Fail closed: no share sheet without a written artifact.
        }
    }

    private func cleanupTempFile() {
        if let tempFileURL {
            try? FileManager.default.removeItem(at: tempFileURL)
            self.tempFileURL = nil
        }
    }
}

/// Modern CoreGraphics share card renderer matching `EncoderShareCardRenderer`
/// visual language across 4:5, 9:16, and 1:1 formats.
enum FvpShareCardRenderer {
    static func render(
        profile: FvpProfileResult,
        points: [FvpConditionPoint],
        bodyMassKg: Double,
        athleteName: String?,
        format: ShareCardFormat,
        dark: Bool,
        colorblindMode: Bool,
        language: AppLanguage,
        locale: Locale,
        fvpProtocol: FvpProtocol? = nil,
        pushOffM: Double? = nil,
        date: Date? = nil
    ) -> UIImage? {
        let size = format.size
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: rendererFormat)
        let theme = OpenJumpThemeColors.resolve(
            colorScheme: dark ? .dark : .light,
            colorblindMode: colorblindMode
        )

        let bgTop = dark
            ? UIColor(red: 0.055, green: 0.08, blue: 0.095, alpha: 1)
            : UIColor(red: 0.985, green: 0.988, blue: 0.98, alpha: 1)
        let bgBottom = dark
            ? UIColor(red: 0.03, green: 0.045, blue: 0.06, alpha: 1)
            : UIColor(red: 0.94, green: 0.955, blue: 0.95, alpha: 1)
        let cardSurface = dark
            ? UIColor(red: 0.10, green: 0.14, blue: 0.16, alpha: 0.94)
            : UIColor.white.withAlphaComponent(0.95)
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
        let dataBlue = UIColor(theme.dataBlue)
        let positiveColor = UIColor(theme.positive)
        let interp = FvpInterpretation.evaluate(profile: profile)
        let verdictColor = UIColor(interp.tint(in: theme))

        return renderer.image { context in
            let cg = context.cgContext
            let w = size.width
            let h = size.height
            let margin = w * 0.065
            let contentW = w - 2 * margin
            let isSquare = (format == .square1x1)
            let isStory = (format == .story9x16)

            // 1. Subtle vertical gradient backdrop
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [bgTop.cgColor, bgBottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            } else {
                cg.setFillColor(bgTop.cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
            }

            // 2. Top accent bar + brand lockup
            let topBarH: CGFloat = isSquare ? 14 : 18
            cg.setFillColor(accent.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: w, height: topBarH))

            let brandY: CGFloat = isStory ? h * 0.055 : (isSquare ? h * 0.070 : h * 0.062)
            drawCenteredBrandLockup(
                in: cg,
                width: w,
                centerY: brandY,
                logoSide: w * 0.058,
                fontSize: w * 0.044,
                color: accent
            )

            // 3. Title + optional protocol badge
            let titleY = brandY + (isStory ? h * 0.050 : (isSquare ? h * 0.068 : h * 0.058))
            let titleText = AppText.string("fvp.shortTitle", language: language)
            let titleFont = fittedFont(titleText, maxWidth: contentW * 0.72, base: w * 0.048, min: w * 0.032, weight: .bold)
            if let fvpProtocol {
                let badgeText = fvpProtocol.rawValue
                let badgeFont = UIFont.systemFont(ofSize: w * 0.025, weight: .bold)
                let titleSize = (titleText as NSString).size(withAttributes: [.font: titleFont])
                let badgeSize = (badgeText as NSString).size(withAttributes: [.font: badgeFont])
                let badgeW = badgeSize.width + 28
                let badgeH = badgeSize.height + 12
                let gap: CGFloat = 14
                let totalW = titleSize.width + gap + badgeW
                let startX = (w - totalW) / 2
                (titleText as NSString).draw(
                    at: CGPoint(x: startX, y: titleY - titleSize.height / 2),
                    withAttributes: [.font: titleFont, .foregroundColor: primaryText]
                )
                let badgeRect = CGRect(x: startX + titleSize.width + gap, y: titleY - badgeH / 2, width: badgeW, height: badgeH)
                fillRounded(cg, rect: badgeRect, radius: badgeH / 2, fill: accent.withAlphaComponent(dark ? 0.28 : 0.14), stroke: accent.withAlphaComponent(0.4), lineWidth: 1.5)
                drawCentered(badgeText, font: badgeFont, color: accent, centerX: badgeRect.midX, centerY: badgeRect.midY, maxWidth: badgeW - 10)
            } else {
                drawCentered(titleText, font: titleFont, color: primaryText, centerX: w / 2, centerY: titleY, maxWidth: contentW)
            }

            // 4. Metadata subtitle
            let metaY = titleY + (isStory ? h * 0.028 : (isSquare ? h * 0.042 : h * 0.034))
            var metaParts: [String] = []
            if let athleteName, !athleteName.isEmpty { metaParts.append(athleteName) }
            if bodyMassKg > 0 {
                metaParts.append("\(formatNum(bodyMassKg, locale: locale, decimals: 1)) kg")
            }
            if let pushOffM, pushOffM > 0 {
                metaParts.append("h_po \(formatNum(pushOffM * 100.0, locale: locale, decimals: 1)) cm")
            }
            if let date {
                metaParts.append(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
            }
            if !metaParts.isEmpty {
                let metaStr = metaParts.joined(separator: "  ·  ")
                let metaFont = fittedFont(metaStr, maxWidth: contentW, base: w * 0.028, min: w * 0.020, weight: .medium)
                drawCentered(metaStr, font: metaFont, color: secondaryText, centerX: w / 2, centerY: metaY, maxWidth: contentW)
            }

            // 5. Hero Card (Pmax or F0 fallback + Imbalance verdict pill)
            let gap = isSquare ? h * 0.022 : h * 0.020
            var cursorY = metaY + (isStory ? h * 0.038 : (isSquare ? h * 0.036 : h * 0.034))
            let heroH: CGFloat = isStory ? h * 0.145 : (isSquare ? h * 0.185 : h * 0.165)
            let heroRect = CGRect(x: margin, y: cursorY, width: contentW, height: heroH)
            fillRounded(cg, rect: heroRect, radius: 24, fill: cardSurface, stroke: cardBorder, lineWidth: 1.5)

            let heroHasPmax = (profile.pmaxW != nil)
            let heroLabel = heroHasPmax ? "Pmax" : "F₀"
            let heroValue: String = heroHasPmax
                ? formattedMetricParts(value: profile.pmaxW!, unit: "W", locale: locale).combined
                : formattedMetricParts(value: profile.f0N, unit: "N", locale: locale).combined
            let heroSub: String? = heroHasPmax
                ? profile.pmaxRelWPerKg.map { "\(formatNum($0, locale: locale, decimals: 1)) W/kg" }
                : profile.f0RelNPerKg.map { "\(formatNum($0, locale: locale, decimals: 1)) N/kg" }

            drawCentered(heroLabel, font: .systemFont(ofSize: w * 0.026, weight: .bold), color: accent, centerX: heroRect.midX, centerY: heroRect.minY + heroH * 0.20, maxWidth: heroRect.width - 48)
            let heroValFont = fittedFont(heroValue, maxWidth: heroRect.width - 64, base: isSquare ? w * 0.088 : w * 0.095, min: w * 0.055, weight: .heavy, monospaced: true)
            drawCentered(heroValue, font: heroValFont, color: primaryText, centerX: heroRect.midX, centerY: heroRect.minY + heroH * 0.48, maxWidth: heroRect.width - 64)

            // Verdict pill + optional relative value
            let pillBaseText = AppText.string(interp.titleKey, language: language)
            let imbPart = profile.fvImbalancePercent.map { imb -> String in
                let sign = imb >= 0 ? "+" : ""
                return " (\(sign)\(formatNum(imb, locale: locale, decimals: 0))%)"
            } ?? ""
            let verdictText = (heroSub != nil ? "\(heroSub!)  ·  " : "") + pillBaseText + imbPart
            let pillFont = fittedFont(verdictText, maxWidth: heroRect.width - 76, base: w * 0.024, min: w * 0.018, weight: .bold)
            let pillTextW = (verdictText as NSString).size(withAttributes: [.font: pillFont]).width
            let pillW = min(heroRect.width - 48, pillTextW + 34)
            let pillH = w * 0.044
            let pillRect = CGRect(x: heroRect.midX - pillW / 2, y: heroRect.minY + heroH * 0.72, width: pillW, height: pillH)
            fillRounded(cg, rect: pillRect, radius: pillH / 2, fill: verdictColor.withAlphaComponent(dark ? 0.24 : 0.12), stroke: verdictColor.withAlphaComponent(0.35), lineWidth: 1.2)
            drawCentered(verdictText, font: pillFont, color: verdictColor, centerX: pillRect.midX, centerY: pillRect.midY, maxWidth: pillW - 18)

            cursorY = heroRect.maxY + gap

            // 6. 3-Tile KPI Row (F0, V0, R²)
            let kpiGap: CGFloat = 18
            let kpiW = (contentW - 2 * kpiGap) / 3
            let kpiH: CGFloat = isStory ? h * 0.095 : (isSquare ? h * 0.125 : h * 0.112)
            let kpis: [(label: String, value: String, detail: String)] = [
                (
                    "F₀",
                    formattedMetricParts(value: profile.f0N, unit: "N", locale: locale).combined,
                    profile.f0RelNPerKg.map { "\(formatNum($0, locale: locale, decimals: 1)) N/kg" } ?? " "
                ),
                (
                    "V₀",
                    profile.v0Mps.map { formattedMetricParts(value: $0, unit: "m/s", locale: locale).combined } ?? "—",
                    " "
                ),
                (
                    "R²",
                    profile.r2.map { formatNum($0, locale: locale, decimals: 3) } ?? "—",
                    "\(profile.n) \(AppText.string("history.unit.loads", language: language))"
                ),
            ]
            for (idx, kpi) in kpis.enumerated() {
                let rect = CGRect(x: margin + CGFloat(idx) * (kpiW + kpiGap), y: cursorY, width: kpiW, height: kpiH)
                fillRounded(cg, rect: rect, radius: 20, fill: cardSurface, stroke: cardBorder, lineWidth: 1.5)
                drawCentered(kpi.label, font: .systemFont(ofSize: w * 0.024, weight: .bold), color: accent, centerX: rect.midX, centerY: rect.minY + kpiH * 0.24, maxWidth: kpiW - 24)
                let valFont = fittedFont(kpi.value, maxWidth: kpiW - 28, base: w * 0.044, min: w * 0.028, weight: .bold, monospaced: true)
                drawCentered(kpi.value, font: valFont, color: primaryText, centerX: rect.midX, centerY: rect.minY + kpiH * 0.56, maxWidth: kpiW - 24)
                drawCentered(kpi.detail, font: .monospacedDigitSystemFont(ofSize: w * 0.021, weight: .medium), color: secondaryText, centerX: rect.midX, centerY: rect.minY + kpiH * 0.81, maxWidth: kpiW - 20)
            }

            cursorY += kpiH + gap

            // 7. Pro F–V Chart Card
            let footerReserve: CGFloat = isStory ? h * 0.075 : (isSquare ? h * 0.075 : h * 0.068)
            let chartH = max(200, h - cursorY - footerReserve)
            let chartRect = CGRect(x: margin, y: cursorY, width: contentW, height: chartH)
            fillRounded(cg, rect: chartRect, radius: 24, fill: cardSurface, stroke: cardBorder, lineWidth: 1.5)

            let chartTitleY = chartRect.minY + 34
            let chartTitle = AppText.string("fvp.chartFV", language: language)
            let chartTitleFont = UIFont.systemFont(ofSize: w * 0.026, weight: .bold)
            (chartTitle as NSString).draw(
                at: CGPoint(x: chartRect.minX + 32, y: chartTitleY - chartTitleFont.lineHeight / 2),
                withAttributes: [.font: chartTitleFont, .foregroundColor: primaryText]
            )

            // Plot area inside chart card
            let legendH: CGFloat = 34
            let plotLeft = chartRect.minX + 76
            let plotRight = chartRect.maxX - 38
            let plotTop = chartRect.minY + 68
            let plotBottom = chartRect.maxY - 56 - legendH
            let plot = CGRect(x: plotLeft, y: plotTop, width: max(10, plotRight - plotLeft), height: max(10, plotBottom - plotTop))

            let mass = max(bodyMassKg, 0.001)
            let f0Rel = profile.f0N / mass
            let optIntercepts: (f0Rel: Double, v0: Double)? = {
                guard let pmax = profile.pmaxW, let sfvOpt = profile.sfvOptNsPerM,
                      pmax.isFinite, pmax > 0, sfvOpt.isFinite, sfvOpt > 0 else { return nil }
                let f0Opt = 2.0 * (pmax * sfvOpt).squareRoot() / mass
                let v0Opt = 2.0 * (pmax / sfvOpt).squareRoot()
                guard f0Opt.isFinite, v0Opt.isFinite, f0Opt > 0, v0Opt > 0 else { return nil }
                return (f0Opt, v0Opt)
            }()

            let maxPointV = points.map(\.velocityMps).max() ?? profile.vMaxMps
            let maxPointF = points.map { $0.forceN / mass }.max() ?? (profile.fMaxN / mass)
            let xMax = max(max(profile.v0Mps ?? maxPointV, maxPointV, optIntercepts?.v0 ?? 0) * 1.12, 0.5)
            let yMax = max(max(max(f0Rel, 0), maxPointF, optIntercepts?.f0Rel ?? 0) * 1.15, 1.0)
            func px(_ v: Double) -> CGFloat { plot.minX + CGFloat(v / xMax) * plot.width }
            func py(_ f: Double) -> CGFloat { plot.maxY - CGFloat(f / yMax) * plot.height }

            // Gridlines + numeric ticks
            let tickFont = UIFont.monospacedDigitSystemFont(ofSize: w * 0.019, weight: .medium)
            for i in 0...4 {
                let frac = Double(i) / 4.0
                let yVal = yMax * frac
                let yPos = py(yVal)
                cg.setStrokeColor(secondaryText.withAlphaComponent(i == 0 ? 0.50 : 0.18).cgColor)
                cg.setLineWidth(i == 0 ? 2 : 1.2)
                cg.move(to: CGPoint(x: plot.minX, y: yPos))
                cg.addLine(to: CGPoint(x: plot.maxX, y: yPos))
                cg.strokePath()
                let yStr = formatNum(yVal, locale: locale, decimals: 0)
                let ySize = (yStr as NSString).size(withAttributes: [.font: tickFont])
                (yStr as NSString).draw(
                    at: CGPoint(x: plot.minX - 12 - ySize.width, y: yPos - ySize.height / 2),
                    withAttributes: [.font: tickFont, .foregroundColor: secondaryText]
                )

                let xVal = xMax * frac
                let xPos = px(xVal)
                if i > 0 {
                    cg.setStrokeColor(secondaryText.withAlphaComponent(0.14).cgColor)
                    cg.setLineWidth(1.0)
                    cg.move(to: CGPoint(x: xPos, y: plot.minY))
                    cg.addLine(to: CGPoint(x: xPos, y: plot.maxY))
                    cg.strokePath()
                }
                let xStr = formatNum(xVal, locale: locale, decimals: 1)
                let xSize = (xStr as NSString).size(withAttributes: [.font: tickFont])
                (xStr as NSString).draw(
                    at: CGPoint(x: xPos - xSize.width / 2, y: plot.maxY + 10),
                    withAttributes: [.font: tickFont, .foregroundColor: secondaryText]
                )
            }

            // Left Y axis
            cg.setStrokeColor(secondaryText.withAlphaComponent(0.50).cgColor)
            cg.setLineWidth(2)
            cg.move(to: CGPoint(x: plot.minX, y: plot.minY))
            cg.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
            cg.strokePath()

            // Clipped lines (optimal slope + athlete OLS line)
            cg.saveGState()
            cg.clip(to: plot.insetBy(dx: -2, dy: -2))
            if let opt = optIntercepts {
                cg.setStrokeColor(positiveColor.withAlphaComponent(0.90).cgColor)
                cg.setLineWidth(4.5)
                cg.setLineDash(phase: 0, lengths: [14, 10])
                cg.move(to: CGPoint(x: px(0), y: py(opt.f0Rel)))
                cg.addLine(to: CGPoint(x: px(opt.v0), y: py(0)))
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])
            }

            cg.setStrokeColor(dataBlue.cgColor)
            cg.setLineWidth(5.5)
            cg.setLineCap(.round)
            if let v0 = profile.v0Mps {
                cg.move(to: CGPoint(x: px(0), y: py(f0Rel)))
                cg.addLine(to: CGPoint(x: px(v0), y: py(0)))
            } else {
                let fMin = (profile.f0N - profile.sfvNsPerM * profile.vMinMps) / mass
                let fMax = (profile.f0N - profile.sfvNsPerM * profile.vMaxMps) / mass
                cg.move(to: CGPoint(x: px(profile.vMinMps), y: py(fMin)))
                cg.addLine(to: CGPoint(x: px(profile.vMaxMps), y: py(fMax)))
            }
            cg.strokePath()
            cg.restoreGState()

            // Measured load dots + staggered non-overlapping tags
            let tagFont = UIFont.monospacedDigitSystemFont(ofSize: w * 0.019, weight: .bold)
            let sortedPoints = points.sorted { $0.velocityMps < $1.velocityMps }
            var lastTagX: CGFloat?
            var placeAbove = true
            for pt in sortedPoints {
                let cx = px(pt.velocityMps)
                let cy = py(pt.forceN / mass)
                let r: CGFloat = 11
                let dotRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                cg.setFillColor(accent.cgColor)
                cg.fillEllipse(in: dotRect)
                cg.setStrokeColor(cardSurface.cgColor)
                cg.setLineWidth(3)
                cg.strokeEllipse(in: dotRect)

                if let prev = lastTagX, abs(cx - prev) < 64 {
                    placeAbove.toggle()
                } else {
                    placeAbove = true
                }
                lastTagX = cx
                let added = max(0, pt.totalMassKg - bodyMassKg)
                let isWhole = abs(added - added.rounded()) < 0.05
                let tag = "+\(formatNum(added, locale: locale, decimals: isWhole ? 0 : 1))"
                let tSize = (tag as NSString).size(withAttributes: [.font: tagFont])
                let tx = min(max(cx - tSize.width / 2, plot.minX + 4), plot.maxX - tSize.width - 4)
                let ty = placeAbove
                    ? max(plot.minY + 4, cy - r - 6 - tSize.height)
                    : min(plot.maxY - tSize.height - 4, cy + r + 6)
                (tag as NSString).draw(
                    at: CGPoint(x: tx, y: ty),
                    withAttributes: [.font: tagFont, .foregroundColor: primaryText.withAlphaComponent(0.85)]
                )
            }

            // Legend + axis note at bottom of chart card
            let legY = chartRect.maxY - 26
            let legFont = UIFont.systemFont(ofSize: w * 0.019, weight: .semibold)
            var legX = chartRect.minX + 32
            cg.setStrokeColor(dataBlue.cgColor)
            cg.setLineWidth(4.5)
            cg.move(to: CGPoint(x: legX, y: legY))
            cg.addLine(to: CGPoint(x: legX + 30, y: legY))
            cg.strokePath()
            legX += 40
            let athleteLabel = AppText.string("fvp.chart.legend.athlete", language: language)
            let athleteSize = (athleteLabel as NSString).size(withAttributes: [.font: legFont])
            (athleteLabel as NSString).draw(
                at: CGPoint(x: legX, y: legY - athleteSize.height / 2),
                withAttributes: [.font: legFont, .foregroundColor: secondaryText]
            )
            legX += athleteSize.width + 28

            if optIntercepts != nil {
                cg.setStrokeColor(positiveColor.cgColor)
                cg.setLineWidth(4.5)
                cg.setLineDash(phase: 0, lengths: [10, 6])
                cg.move(to: CGPoint(x: legX, y: legY))
                cg.addLine(to: CGPoint(x: legX + 30, y: legY))
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])
                legX += 40
                let optLabel = AppText.string("fvp.chart.legend.optimal", language: language)
                let optSize = (optLabel as NSString).size(withAttributes: [.font: legFont])
                (optLabel as NSString).draw(
                    at: CGPoint(x: legX, y: legY - optSize.height / 2),
                    withAttributes: [.font: legFont, .foregroundColor: secondaryText]
                )
            }

            let axisNote = AppText.string("fvp.chart.axisFV", language: language)
            let axisFont = UIFont.systemFont(ofSize: w * 0.017, weight: .regular)
            let axisSize = (axisNote as NSString).size(withAttributes: [.font: axisFont])
            if legX + 160 < chartRect.maxX - 32 {
                (axisNote as NSString).draw(
                    at: CGPoint(x: chartRect.maxX - 32 - axisSize.width, y: legY - axisSize.height / 2),
                    withAttributes: [.font: axisFont, .foregroundColor: secondaryText.withAlphaComponent(0.8)]
                )
            }

            // 8. Footer
            let footerY = h - footerReserve * 0.45
            drawCentered("OpenJump", font: .systemFont(ofSize: w * 0.025, weight: .semibold), color: secondaryText.withAlphaComponent(0.8), centerX: w / 2, centerY: footerY, maxWidth: contentW)
        }
    }

    private static func formatNum(_ value: Double, locale: Locale, decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }

    private static func fillRounded(
        _ cg: CGContext,
        rect: CGRect,
        radius: CGFloat,
        fill: UIColor,
        stroke: UIColor? = nil,
        lineWidth: CGFloat = 1
    ) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
        cg.saveGState()
        cg.addPath(path.cgPath)
        cg.setFillColor(fill.cgColor)
        cg.fillPath()
        if let stroke {
            cg.addPath(path.cgPath)
            cg.setStrokeColor(stroke.cgColor)
            cg.setLineWidth(lineWidth)
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private static func fittedFont(
        _ text: String,
        maxWidth: CGFloat,
        base: CGFloat,
        min minSize: CGFloat,
        weight: UIFont.Weight,
        monospaced: Bool = false
    ) -> UIFont {
        var size = base
        while size > minSize {
            let font = monospaced
                ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                : UIFont.systemFont(ofSize: size, weight: weight)
            if (text as NSString).size(withAttributes: [.font: font]).width <= maxWidth {
                return font
            }
            size -= 1.5
        }
        return monospaced
            ? UIFont.monospacedDigitSystemFont(ofSize: minSize, weight: weight)
            : UIFont.systemFont(ofSize: minSize, weight: weight)
    }

    private static func drawCentered(
        _ text: String,
        font: UIFont,
        color: UIColor,
        centerX: CGFloat,
        centerY: CGFloat,
        maxWidth: CGFloat
    ) {
        let naturalW = (text as NSString).size(withAttributes: [.font: font]).width
        let scaled = font.withSize(font.pointSize * min(1, maxWidth / max(1, naturalW)))
        let attr = NSAttributedString(string: text, attributes: [.font: scaled, .foregroundColor: color])
        let bounds = attr.boundingRect(with: CGSize(width: maxWidth, height: 240), options: [.usesLineFragmentOrigin], context: nil)
        attr.draw(in: CGRect(x: centerX - bounds.width / 2, y: centerY - bounds.height / 2, width: bounds.width, height: bounds.height))
    }
}
#endif
