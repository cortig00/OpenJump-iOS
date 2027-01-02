#if os(iOS)
import CoreGraphics
import OpenJumpCore
import UIKit

/// ARGB palette for video HUD overlays (dark/light, normal/colorblind).
private struct VideoHudPalette {
    let pillBg: UIColor
    let pillBorder: UIColor
    let cardBgTop: UIColor
    let cardBgBottom: UIColor
    let cardBorder: UIColor
    let accent: UIColor
    let accentBg: UIColor
    let activeDot: UIColor
    let textPrimary: UIColor
    let textSecondary: UIColor
    let textMuted: UIColor
    let divider: UIColor
    let repDotIdle: UIColor
    let repDotDone: UIColor
    let repDotActive: UIColor
    let chartBg: UIColor
    let chartBorder: UIColor
    let chartGrid: UIColor
    let chartZeroLine: UIColor
    let chartRefLine: UIColor
    let chartVelLine: UIColor
    let chartVelFill: UIColor
    let chartPosLine: UIColor
    let chartDotHalo: UIColor

    static func resolve(light: Bool, colorblind: Bool) -> VideoHudPalette {
        switch (light, colorblind) {
        case (false, false): return darkNormal
        case (true, false): return lightNormal
        case (false, true): return darkColorblind
        case (true, true): return lightColorblind
        }
    }

    private static func color(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    private static let darkNormal = VideoHudPalette(
        pillBg: color(0x0A1412, alpha: 0.80), pillBorder: color(0x5AD2B8, alpha: 0.33),
        cardBgTop: color(0x0B1714, alpha: 0.92), cardBgBottom: color(0x08110F, alpha: 0.94),
        cardBorder: color(0x5AD2B8, alpha: 0.40), accent: color(0x67D1B8),
        accentBg: color(0x67D1B8, alpha: 0.20), activeDot: color(0x2EE59D),
        textPrimary: color(0xF2FAF7), textSecondary: color(0xC5DDD6),
        textMuted: color(0x8EAFA6), divider: color(0xFFFFFF, alpha: 0.18),
        repDotIdle: color(0xFFFFFF, alpha: 0.27), repDotDone: color(0x3E9C87),
        repDotActive: color(0x67D1B8), chartBg: color(0x060D0B, alpha: 0.97),
        chartBorder: color(0x5AD2B8, alpha: 0.40), chartGrid: color(0xFFFFFF, alpha: 0.10),
        chartZeroLine: color(0xFFFFFF, alpha: 0.40), chartRefLine: color(0xF2C66D, alpha: 0.60),
        chartVelLine: color(0x2EE59D), chartVelFill: color(0x2EE59D, alpha: 0.22),
        chartPosLine: color(0x60C2FF, alpha: 0.86), chartDotHalo: color(0xFFFFFF)
    )

    private static let lightNormal = VideoHudPalette(
        pillBg: color(0xF6FBFA, alpha: 0.94), pillBorder: color(0x0F6E5D, alpha: 0.40),
        cardBgTop: color(0xF8FCFB, alpha: 0.96), cardBgBottom: color(0xEAF4F1, alpha: 0.97),
        cardBorder: color(0x0F6E5D, alpha: 0.40), accent: color(0x0E6C5B),
        accentBg: color(0x0E6C5B, alpha: 0.13), activeDot: color(0x0C8A6E),
        textPrimary: color(0x0D1D1A), textSecondary: color(0x344C46),
        textMuted: color(0x567069), divider: color(0x0E6C5B, alpha: 0.14),
        repDotIdle: color(0x0E6C5B, alpha: 0.20), repDotDone: color(0x52A896),
        repDotActive: color(0x0E6C5B), chartBg: color(0xFFFFFF, alpha: 0.99),
        chartBorder: color(0x0F6E5D, alpha: 0.33), chartGrid: color(0x0F6E5D, alpha: 0.10),
        chartZeroLine: color(0x0F6E5D, alpha: 0.40), chartRefLine: color(0xC87A08, alpha: 0.60),
        chartVelLine: color(0x0B8A6E), chartVelFill: color(0x0B8A6E, alpha: 0.19),
        chartPosLine: color(0x1E70B9, alpha: 0.85), chartDotHalo: color(0x0D1D1A, alpha: 0.80)
    )

    private static let darkColorblind = VideoHudPalette(
        pillBg: color(0x0A1412, alpha: 0.80), pillBorder: color(0x56B4E9, alpha: 0.40),
        cardBgTop: color(0x0B1714, alpha: 0.92), cardBgBottom: color(0x08110F, alpha: 0.94),
        cardBorder: color(0x56B4E9, alpha: 0.40), accent: color(0x56B4E9),
        accentBg: color(0x56B4E9, alpha: 0.20), activeDot: color(0x56B4E9),
        textPrimary: color(0xF2FAF7), textSecondary: color(0xC5DDD6),
        textMuted: color(0x8EAFA6), divider: color(0xFFFFFF, alpha: 0.18),
        repDotIdle: color(0xFFFFFF, alpha: 0.27), repDotDone: color(0x0072B2),
        repDotActive: color(0x56B4E9), chartBg: color(0x060D0B, alpha: 0.97),
        chartBorder: color(0x56B4E9, alpha: 0.40), chartGrid: color(0xFFFFFF, alpha: 0.10),
        chartZeroLine: color(0xFFFFFF, alpha: 0.40), chartRefLine: color(0xF0E442, alpha: 0.73),
        chartVelLine: color(0x56B4E9), chartVelFill: color(0x56B4E9, alpha: 0.22),
        chartPosLine: color(0xCC79A7, alpha: 0.90), chartDotHalo: color(0xFFFFFF)
    )

    private static let lightColorblind = VideoHudPalette(
        pillBg: color(0xF6FBFA, alpha: 0.94), pillBorder: color(0x0072B2, alpha: 0.40),
        cardBgTop: color(0xF8FCFB, alpha: 0.96), cardBgBottom: color(0xEAF4F1, alpha: 0.97),
        cardBorder: color(0x0072B2, alpha: 0.40), accent: color(0x0072B2),
        accentBg: color(0x0072B2, alpha: 0.13), activeDot: color(0x0072B2),
        textPrimary: color(0x0D1D1A), textSecondary: color(0x344C46),
        textMuted: color(0x567069), divider: color(0x0072B2, alpha: 0.14),
        repDotIdle: color(0x0072B2, alpha: 0.20), repDotDone: color(0x56B4E9),
        repDotActive: color(0x0072B2), chartBg: color(0xFFFFFF, alpha: 0.99),
        chartBorder: color(0x0072B2, alpha: 0.33), chartGrid: color(0x0072B2, alpha: 0.10),
        chartZeroLine: color(0x0072B2, alpha: 0.40), chartRefLine: color(0x9E6300, alpha: 0.72),
        chartVelLine: color(0x0072B2), chartVelFill: color(0x0072B2, alpha: 0.19),
        chartPosLine: color(0x882255, alpha: 0.86), chartDotHalo: color(0x0D1D1A, alpha: 0.80)
    )
}

/// Draws the Android-parity video HUD, logo badge and trajectory path with
/// CoreGraphics/UIKit. The caller must provide a top-down UIKit drawing
/// context via `UIGraphicsPushContext` (or `UIGraphicsImageRenderer`).
enum VideoHudRenderer {
    private static let chartProgressBuckets = VideoHudResolver.chartProgressBuckets

    static func drawOverlays(
        videoWidth: Int,
        videoHeight: Int,
        presentationSize: CGSize,
        spec: VideoHudSpec,
        frameState: VideoHudFrameState,
        options: VideoExportOptions,
        logo: UIImage?,
        timeline: TrajectoryTimeline?,
        sourcePtsUs: Int64,
        clipStartUs: Int64,
        repStartsUs: [Int64],
        colorblind: Bool
    ) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let w = max(videoWidth, 1)
        let h = max(videoHeight, 1)
        let scale = min(max(CGFloat(min(w, h)) / 720.0, 0.55), 3.2)
        let palette = VideoHudPalette.resolve(light: options.lightTheme, colorblind: colorblind)

        if options.showTrajectory, let timeline {
            drawTrajectory(
                context: context, timeline: timeline, sourcePtsUs: sourcePtsUs,
                clipStartUs: clipStartUs, repStartsUs: repStartsUs,
                targetSize: CGSize(width: w, height: h), presentationSize: presentationSize,
                mode: options.trajectoryMode, colorblind: colorblind, scale: scale
            )
        }

        let secondary = (frameState.secondaryMetrics.isEmpty ? spec.secondaryMetrics : frameState.secondaryMetrics).prefix(3)
        let estimatedPower = options.includeEstimatedPower ? Array(spec.estimatedPowerMetrics.prefix(2)) : []
        let estimatedNote = estimatedPower.isEmpty ? nil : spec.estimatedPowerNote
        let athleteText = options.includeAthleteName ? spec.athleteName : nil
        let showRepDots = (2...12).contains(frameState.totalReps)
        let showLiveChart = options.showLiveChart && spec.hasLiveTelemetryChart
        let layout = VideoExportHudLayout.compute(
            videoWidth: w, videoHeight: h, options: options,
            hasSecondaryMetrics: !secondary.isEmpty,
            hasAthleteRow: athleteText != nil || estimatedNote != nil,
            hasRepDots: showRepDots,
            hasLiveChart: showLiveChart,
            hasEstimatedPowerRow: !estimatedPower.isEmpty,
            hasInstantaneousHeight: frameState.instantaneousHeightText != nil
        )
        if let rect = layout.logoRect {
            drawLogoBadge(rect: rect, title: spec.brandTitle, palette: palette, scale: scale, logo: logo)
        }
        if let rect = layout.hudRect {
            drawHudCard(
                rect: rect, spec: spec, frameState: frameState,
                secondary: Array(secondary), estimatedPower: estimatedPower,
                estimatedNote: estimatedNote, athleteText: athleteText,
                showRepDots: showRepDots, showLiveChart: showLiveChart,
                palette: palette, scale: scale
            )
        }
    }

    // MARK: - Trajectory

    private static func drawTrajectory(
        context: CGContext,
        timeline: TrajectoryTimeline,
        sourcePtsUs: Int64,
        clipStartUs: Int64,
        repStartsUs: [Int64],
        targetSize: CGSize,
        presentationSize: CGSize,
        mode: VideoTrajectoryMode,
        colorblind: Bool,
        scale: CGFloat
    ) {
        guard presentationSize.width > 0, presentationSize.height > 0 else { return }
        let samples = timeline.samples
        guard !samples.isEmpty, let target = timeline.indexAtOrBefore(sourcePtsUs) else { return }
        var startIndex = 0
        if mode == .perRep, !repStartsUs.isEmpty {
            if let activeRepStart = repStartsUs.last(where: { $0 <= sourcePtsUs }) {
                if let idx = samples.firstIndex(where: { $0.ptsUs >= activeRepStart }) {
                    startIndex = idx
                }
            }
        } else if let firstAtOrAfterClip = samples.firstIndex(where: { $0.ptsUs >= clipStartUs }) {
            startIndex = firstAtOrAfterClip
        }
        guard startIndex <= target else { return }
        let sx = targetSize.width / presentationSize.width
        let sy = targetSize.height / presentationSize.height
        let lineWidth = max(3.0 * scale, 1.8)
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(lineWidth)
        var previous: TrackingPoint?
        for index in startIndex...target {
            let sample = samples[index]
            let step = trajectoryPathStep(previousPoint: previous, sample: sample)
            if let from = step.lineFrom, let to = step.lineTo {
                context.setStrokeColor(statusColor(sample.status, colorblind: colorblind).withAlphaComponent(210.0 / 255.0).cgColor)
                context.move(to: CGPoint(x: CGFloat(from.x) * sx, y: CGFloat(from.y) * sy))
                context.addLine(to: CGPoint(x: CGFloat(to.x) * sx, y: CGFloat(to.y) * sy))
                context.strokePath()
            }
            previous = step.nextPreviousPoint
        }
        context.restoreGState()
    }

    private static func statusColor(_ status: TrackingStatus, colorblind: Bool) -> UIColor {
        switch status {
        case .tracked, .reanchored:
            return colorblind ? UIColor(red: 86 / 255, green: 180 / 255, blue: 233 / 255, alpha: 1)
                : UIColor(red: 57 / 255, green: 229 / 255, blue: 140 / 255, alpha: 1)
        case .uncertain:
            return colorblind ? UIColor(red: 240 / 255, green: 228 / 255, blue: 66 / 255, alpha: 1)
                : UIColor(red: 255 / 255, green: 183 / 255, blue: 77 / 255, alpha: 1)
        case .lost:
            return colorblind ? UIColor(red: 213 / 255, green: 94 / 255, blue: 0, alpha: 1)
                : UIColor(red: 255 / 255, green: 82 / 255, blue: 82 / 255, alpha: 1)
        }
    }

    // MARK: - Logo badge

    private static func drawLogoBadge(rect: VideoHudRect, title: String, palette: VideoHudPalette, scale: CGFloat, logo: UIImage?) {
        let box = CGRect(x: rect.left, y: rect.top, width: rect.width, height: rect.height)
        let radius = box.height / 2
        let bg = UIBezierPath(roundedRect: box, cornerRadius: radius)
        palette.pillBg.setFill()
        bg.fill()
        palette.pillBorder.setStroke()
        bg.lineWidth = max(1.6 * scale, 1)
        bg.stroke()

        let padX = 12 * scale
        let iconSize = box.height * 0.64
        let iconTextGap = 8 * scale
        let maxFont = 20 * scale
        let availTextW = max(box.width - padX * 2 - iconSize - iconTextGap, 24)
        let titleFont = fittedFont(title, maxWidth: availTextW, base: maxFont, min: 10 * scale)
        let titleW = min(textWidth(title, font: titleFont), availTextW)
        let groupW = iconSize + iconTextGap + titleW
        let startX = box.midX - groupW / 2
        let iconRect = CGRect(
            x: startX, y: box.midY - iconSize / 2,
            width: iconSize, height: iconSize
        )
        if let logo {
            let tinted = logo.withTintColor(palette.accent, renderingMode: .alwaysOriginal)
            let clip = UIBezierPath(roundedRect: iconRect, cornerRadius: iconSize * 0.25)
            UIGraphicsGetCurrentContext()?.saveGState()
            clip.addClip()
            tinted.draw(in: iconRect)
            UIGraphicsGetCurrentContext()?.restoreGState()
        } else {
            let dot = CGRect(x: iconRect.midX - iconSize * 0.19, y: iconRect.midY - iconSize * 0.19, width: iconSize * 0.38, height: iconSize * 0.38)
            palette.accent.setFill()
            UIBezierPath(ovalIn: dot).fill()
        }
        let textRect = CGRect(
            x: iconRect.maxX + iconTextGap, y: box.minY,
            width: max(titleW + 2, 20),
            height: box.height
        )
        drawText(title, in: textRect, font: titleFont, color: palette.textPrimary, alignment: .left, verticallyCentered: true)
    }

    // MARK: - HUD card

    private static func drawHudCard(
        rect: VideoHudRect,
        spec: VideoHudSpec,
        frameState: VideoHudFrameState,
        secondary: [VideoHudMetricText],
        estimatedPower: [VideoHudMetricText],
        estimatedNote: String?,
        athleteText: String?,
        showRepDots: Bool,
        showLiveChart: Bool,
        palette: VideoHudPalette,
        scale: CGFloat
    ) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let rf = CGRect(x: rect.left, y: rect.top, width: rect.width, height: rect.height)
        let radius = 20 * scale
        let path = UIBezierPath(roundedRect: rf, cornerRadius: radius)
        context.saveGState()
        path.addClip()
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [palette.cardBgTop.cgColor, palette.cardBgBottom.cgColor] as CFArray,
            locations: [0, 1]
        ) {
            context.drawLinearGradient(gradient, start: CGPoint(x: rf.minX, y: rf.minY), end: CGPoint(x: rf.minX, y: rf.maxY), options: [])
        }
        defer { context.restoreGState() }

        // Dynamic proportional auto-fit so active rows never collide or overflow.
        let hasInst = frameState.instantaneousHeightText != nil
        let hasAthleteRow = athleteText != nil || estimatedNote != nil
        var requiredH = (14.0 * 2 + 28.0 + 18.0 + 46.0) * scale
        if hasInst { requiredH += 20.0 * scale }
        if showRepDots { requiredH += 16.0 * scale }
        if showLiveChart { requiredH += 98.0 * scale }
        if !secondary.isEmpty { requiredH += 54.0 * scale }
        if !estimatedPower.isEmpty { requiredH += 52.0 * scale }
        if hasAthleteRow { requiredH += 22.0 * scale }
        let s = requiredH > rf.height ? scale * max(0.60, rf.height / requiredH) : scale

        // Left accent stripe.
        let stripeColor = frameState.statusTone == .active ? palette.activeDot : palette.accent
        let stripe = UIBezierPath(
            roundedRect: CGRect(x: rf.minX + 8 * s, y: rf.minY + 14 * s, width: 4 * s, height: max(rf.height - 28 * s, 1)),
            cornerRadius: 2 * s
        )
        stripeColor.setFill()
        stripe.fill()

        let padX = 18 * s
        let padY = 14 * s
        let contentLeft = rf.minX + padX + 4 * s
        let contentRight = rf.maxX - padX
        let contentW = max(contentRight - contentLeft, 40 * s)
        var cursorY = rf.minY + padY

        // Row 1: title + status badge.
        let badgeText = frameState.statusBadge?.uppercased()
        var badgeW: CGFloat = 0
        if let badgeText {
            let badgeFont = UIFont.systemFont(ofSize: 13 * s, weight: .bold)
            let textW = min(textWidth(badgeText, font: badgeFont), contentW * 0.45)
            let dotGap: CGFloat = frameState.statusTone == .active ? 12 * s : 0
            let badgeH = 24 * s
            badgeW = min(textW + 18 * s + dotGap, contentW * 0.55)
            let badgeRect = CGRect(x: max(contentRight - badgeW, contentLeft + contentW * 0.45), y: cursorY + 2 * s, width: badgeW, height: badgeH)
            palette.accentBg.setFill()
            UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeH / 2).fill()
            if frameState.statusTone == .active {
                palette.activeDot.setFill()
                UIBezierPath(ovalIn: CGRect(x: badgeRect.minX + 11 * s - 3.6 * s, y: badgeRect.midY - 3.6 * s, width: 7.2 * s, height: 7.2 * s)).fill()
            }
            let badgeColor = frameState.statusTone == .active ? palette.activeDot : palette.accent
            let textX = badgeRect.minX + 9 * s + dotGap
            drawText(
                badgeText, in: CGRect(x: textX, y: badgeRect.minY, width: max(badgeRect.maxX - textX - 6 * s, 8), height: badgeH),
                font: badgeFont, color: badgeColor, alignment: .left, verticallyCentered: true
            )
        }

        let headerText = spec.subtitle.isEmpty ? spec.title : "\(spec.title) · \(spec.subtitle)"
        let titleMaxW = max(contentW - badgeW - (badgeW > 0 ? 10 * s : 0), 36 * s)
        let titleFont = fittedFont(headerText.uppercased(), maxWidth: titleMaxW, base: 15 * s, min: 9 * s)
        drawText(
            headerText.uppercased(), in: CGRect(x: contentLeft, y: cursorY, width: titleMaxW, height: 28 * s),
            font: titleFont, color: palette.textSecondary,
            alignment: .left, verticallyCentered: true
        )
        cursorY += 28 * s

        // Row 2: primary hero + live readout.
        drawText(
            frameState.primaryLabel, in: CGRect(x: contentLeft, y: cursorY, width: contentW, height: 18 * s),
            font: .systemFont(ofSize: 13 * s, weight: .regular), color: palette.textMuted,
            alignment: .left, verticallyCentered: true
        )
        cursorY += 18 * s

        var liveDetailW: CGFloat = 0
        if let liveDetail = frameState.liveDetail {
            let liveFont = fittedFont(liveDetail, maxWidth: contentW * 0.48, base: 19 * s, min: 11 * s)
            liveDetailW = min(textWidth(liveDetail, font: liveFont), contentW * 0.48) + 12 * s
            drawText(
                liveDetail,
                in: CGRect(x: contentRight - (liveDetailW - 12 * s), y: cursorY, width: liveDetailW - 12 * s, height: 46 * s),
                font: liveFont, color: palette.accent, alignment: .right, verticallyCentered: true
            )
        }
        let heroFont = fittedFont(frameState.primaryValue, maxWidth: max(contentW - liveDetailW, 60 * s), base: 36 * s, min: 18 * s)
        drawText(
            frameState.primaryValue, in: CGRect(x: contentLeft, y: cursorY, width: max(contentW - liveDetailW, 60 * s), height: 46 * s),
            font: heroFont, color: palette.textPrimary, alignment: .left, verticallyCentered: true
        )
        cursorY += 46 * s

        if let heightText = frameState.instantaneousHeightText {
            drawText(
                heightText, in: CGRect(x: contentLeft, y: cursorY, width: contentW, height: 18 * s),
                font: .systemFont(ofSize: 13 * s, weight: .semibold), color: palette.accent,
                alignment: .left, verticallyCentered: true
            )
            cursorY += 20 * s
        }

        if showRepDots {
            let count = frameState.totalReps
            let activeRep = frameState.activeRepNumber ?? 0
            let gap = 6 * s
            let dotW = min((contentW - gap * CGFloat(count - 1)) / CGFloat(count), 28 * s)
            let dotH = 5.5 * s
            for i in 1...count {
                let color: UIColor = i == activeRep ? palette.repDotActive : (i < activeRep ? palette.repDotDone : palette.repDotIdle)
                color.setFill()
                UIBezierPath(
                    roundedRect: CGRect(x: contentLeft + CGFloat(i - 1) * (dotW + gap), y: cursorY + 4 * s, width: dotW, height: dotH),
                    cornerRadius: dotH / 2
                ).fill()
            }
            cursorY += 16 * s
        }

        if showLiveChart {
            let reserveBelow = (secondary.isEmpty ? 0 : 54 * s)
                + (estimatedPower.isEmpty ? 0 : 52 * s)
                + (hasAthleteRow ? 22 * s : 0)
                + 14 * s
            let chartH = min(90 * s, max(rf.maxY - reserveBelow - cursorY, 48 * s))
            drawTelemetryChart(
                left: contentLeft, top: cursorY, right: contentRight, bottom: cursorY + chartH,
                spec: spec, frameState: frameState, palette: palette, scale: s
            )
            cursorY += chartH + 10 * s
        }

        if !secondary.isEmpty {
            drawDivider(from: contentLeft, to: contentRight, y: cursorY, color: palette.divider, scale: s)
            cursorY += 9 * s
            drawMetricColumns(secondary, left: contentLeft, right: contentRight, top: cursorY, palette: palette, scale: s)
            cursorY += 44 * s
        }

        if !estimatedPower.isEmpty {
            drawDivider(from: contentLeft, to: contentRight, y: cursorY, color: palette.divider, scale: s)
            cursorY += 9 * s
            drawMetricColumns(estimatedPower, left: contentLeft, right: contentRight, top: cursorY, palette: palette, scale: s)
            cursorY += 42 * s
        }

        if hasAthleteRow {
            let rowTop = cursorY
            var noteReservedW: CGFloat = 0
            if let estimatedNote {
                let noteFont = fittedFont(estimatedNote, maxWidth: contentW * 0.58, base: 11 * s, min: 8 * s, weight: .regular)
                let fitted = min(textWidth(estimatedNote, font: noteFont), contentW * 0.58)
                noteReservedW = fitted + 10 * s
                drawText(
                    estimatedNote, in: CGRect(x: contentRight - fitted, y: rowTop, width: fitted, height: 18 * s),
                    font: noteFont, color: palette.textMuted, alignment: .right, verticallyCentered: true
                )
            }
            if let athleteText {
                let athMaxW = max(contentW - noteReservedW, 36 * s)
                let athFont = fittedFont(athleteText, maxWidth: athMaxW, base: 13 * s, min: 9 * s, weight: .regular)
                drawText(
                    athleteText, in: CGRect(x: contentLeft, y: rowTop, width: athMaxW, height: 18 * s),
                    font: athFont, color: palette.textSecondary,
                    alignment: .left, verticallyCentered: true
                )
            }
        }
        palette.cardBorder.setStroke()
        path.lineWidth = max(1.6 * scale, 1)
        path.stroke()
    }

    private static func drawMetricColumns(
        _ metrics: [VideoHudMetricText], left: CGFloat, right: CGFloat, top: CGFloat,
        palette: VideoHudPalette, scale: CGFloat
    ) {
        guard !metrics.isEmpty else { return }
        let colW = (right - left) / CGFloat(metrics.count)
        for (index, metric) in metrics.enumerated() {
            let x = left + CGFloat(index) * colW
            let maxW = max(colW - 8 * scale, 30 * scale)
            let labelFont = fittedFont(metric.label, maxWidth: maxW, base: 12 * scale, min: 8.5 * scale, weight: .medium)
            let valueFont = fittedFont(metric.value, maxWidth: maxW, base: 17 * scale, min: 11 * scale, weight: .bold)
            drawText(
                metric.label, in: CGRect(x: x, y: top, width: maxW, height: 16 * scale),
                font: labelFont, color: palette.textMuted,
                alignment: .left, verticallyCentered: true
            )
            drawText(
                metric.value, in: CGRect(x: x, y: top + 18 * scale, width: maxW, height: 22 * scale),
                font: valueFont, color: palette.textPrimary,
                alignment: .left, verticallyCentered: true
            )
        }
    }

    private static func drawDivider(from left: CGFloat, to right: CGFloat, y: CGFloat, color: UIColor, scale: CGFloat) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(max(1.2 * scale, 1))
        context.move(to: CGPoint(x: left, y: y))
        context.addLine(to: CGPoint(x: right, y: y))
        context.strokePath()
        context.restoreGState()
    }

    // MARK: - Telemetry chart

    private static func drawTelemetryChart(
        left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat,
        spec: VideoHudSpec, frameState: VideoHudFrameState,
        palette: VideoHudPalette, scale: CGFloat
    ) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let box = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        let bg = UIBezierPath(roundedRect: box, cornerRadius: 12 * scale)
        palette.chartBg.setFill()
        bg.fill()
        palette.chartBorder.setStroke()
        bg.lineWidth = max(1.4 * scale, 1)
        bg.stroke()

        let padX = 10 * scale
        let plotLeft = left + padX
        let plotRight = right - padX
        let plotTop = top + 22 * scale
        let plotBottom = bottom - 8 * scale
        let plotW = max(plotRight - plotLeft, 24 * scale)
        let plotH = max(plotBottom - plotTop, 20 * scale)

        let legendY = top + 6 * scale
        let repLabel = frameState.chartRepNumber.map { "\(spec.repPrefix) \($0)" }
        let baseLegendFont = UIFont.systemFont(ofSize: 10 * scale, weight: .bold)
        let repReservedW: CGFloat = repLabel.map { min(textWidth($0, font: baseLegendFont), plotW * 0.32) + 8 * scale } ?? 0
        let velLegend = spec.chartVelUnit.isEmpty ? "VEL" : "VEL (\(spec.chartVelUnit))"
        let posLegend = spec.chartPosUnit.isEmpty ? "POS" : "POS (\(spec.chartPosUnit))"
        let availLegendW = max(plotW - repReservedW, 40 * scale)
        let dotR = 3.2 * scale
        var legendFontSize = 10 * scale
        var legendFont = UIFont.systemFont(ofSize: legendFontSize, weight: .bold)
        let fixedGaps = dotR * 4 + 18 * scale
        while legendFontSize > 7.5 * scale,
              textWidth(velLegend, font: legendFont) + textWidth(posLegend, font: legendFont) + fixedGaps > availLegendW {
            legendFontSize -= 0.5 * scale
            legendFont = UIFont.systemFont(ofSize: legendFontSize, weight: .bold)
        }
        context.saveGState()
        context.setFillColor(palette.chartVelLine.cgColor)
        context.fillEllipse(in: CGRect(x: plotLeft, y: legendY + 6 * scale - dotR, width: dotR * 2, height: dotR * 2))
        let velW = min(textWidth(velLegend, font: legendFont) + 2, availLegendW * 0.52)
        drawText(velLegend, in: CGRect(x: plotLeft + dotR * 2 + 4 * scale, y: legendY, width: velW, height: 14 * scale), font: legendFont, color: palette.textSecondary, alignment: .left, verticallyCentered: true)
        let posDotX = plotLeft + dotR * 2 + 4 * scale + velW + 8 * scale
        context.setFillColor(palette.chartPosLine.cgColor)
        context.fillEllipse(in: CGRect(x: posDotX, y: legendY + 6 * scale - dotR, width: dotR * 2, height: dotR * 2))
        let posTextX = posDotX + dotR * 2 + 4 * scale
        drawText(posLegend, in: CGRect(x: posTextX, y: legendY, width: max(plotRight - repReservedW - posTextX, 16), height: 14 * scale), font: legendFont, color: palette.textSecondary, alignment: .left, verticallyCentered: true)
        if let repLabel {
            drawText(repLabel, in: CGRect(x: plotRight - repReservedW, y: legendY, width: repReservedW, height: 14 * scale), font: legendFont, color: palette.textMuted, alignment: .right, verticallyCentered: true)
        }
        context.restoreGState()

        let maxVel = max(spec.chartMaxVelMps, 0.2)
        let minVel = min(spec.chartMinVelMps, -0.1)
        let velSpan = max(maxVel - minVel, 0.3)
        let zeroY = plotTop + CGFloat(min(max(maxVel / velSpan, 0), 1)) * plotH

        // Grid top/bottom.
        context.saveGState()
        context.setStrokeColor(palette.chartGrid.cgColor)
        context.setLineWidth(max(scale, 1))
        context.move(to: CGPoint(x: plotLeft, y: plotTop))
        context.addLine(to: CGPoint(x: plotRight, y: plotTop))
        context.move(to: CGPoint(x: plotLeft, y: plotBottom))
        context.addLine(to: CGPoint(x: plotRight, y: plotBottom))
        context.strokePath()
        context.setStrokeColor(palette.chartZeroLine.cgColor)
        context.setLineDash(phase: 0, lengths: [6 * scale, 5 * scale])
        context.move(to: CGPoint(x: plotLeft, y: zeroY))
        context.addLine(to: CGPoint(x: plotRight, y: zeroY))
        context.strokePath()
        context.restoreGState()

        let axisFont = UIFont.systemFont(ofSize: 9 * scale, weight: .regular)
        let topVelText = spec.chartMaxVelLabel ?? String(format: "%.2f", maxVel)
        drawText(topVelText, in: CGRect(x: plotLeft + 2 * scale, y: plotTop, width: plotW * 0.4, height: 12 * scale), font: axisFont, color: palette.chartVelLine.withAlphaComponent(0.8), alignment: .left, verticallyCentered: true)
        if zeroY - plotTop > 16 * scale, plotBottom - zeroY > 4 * scale {
            drawText("0", in: CGRect(x: plotLeft + 2 * scale, y: zeroY - 13 * scale, width: 20 * scale, height: 11 * scale), font: axisFont, color: palette.textMuted, alignment: .left, verticallyCentered: true)
        }
        if let posRange = spec.chartPosRangeLabel, !posRange.isEmpty {
            drawText(posRange, in: CGRect(x: plotRight - 80 * scale, y: plotTop, width: 78 * scale, height: 12 * scale), font: axisFont, color: palette.chartPosLine.withAlphaComponent(0.85), alignment: .right, verticallyCentered: true)
            drawText("0", in: CGRect(x: plotRight - 20 * scale, y: plotBottom - 12 * scale, width: 18 * scale, height: 11 * scale), font: axisFont, color: palette.chartPosLine.withAlphaComponent(0.85), alignment: .right, verticallyCentered: true)
        }

        if spec.chartBestPeakVelMps > 0.05 {
            let refY = plotTop + CGFloat(max(min((maxVel - spec.chartBestPeakVelMps) / velSpan, 1), 0)) * plotH
            context.saveGState()
            context.setStrokeColor(palette.chartRefLine.cgColor)
            context.setLineWidth(max(1.2 * scale, 1))
            context.setLineDash(phase: 0, lengths: [8 * scale, 5 * scale])
            context.move(to: CGPoint(x: plotLeft, y: refY))
            context.addLine(to: CGPoint(x: plotRight, y: refY))
            context.strokePath()
            context.restoreGState()
            let peak = spec.chartBestPeakVelLabel ?? String(format: "%.2f", spec.chartBestPeakVelMps)
            let peakFont = UIFont.systemFont(ofSize: 9 * scale, weight: .bold)
            let peakText = "★ \(peak)"
            let peakW = min(textWidth(peakText, font: peakFont) + 6 * scale, max(plotW * 0.45, 44 * scale))
            let leftGuard = plotLeft + min(textWidth(topVelText, font: axisFont) + 8 * scale, plotW * 0.25)
            let rightGuard = plotRight - ((spec.chartPosRangeLabel?.isEmpty == false) ? min(textWidth(spec.chartPosRangeLabel!, font: axisFont) + 8 * scale, plotW * 0.28) : 0)
            let peakX = min(max(plotLeft + (plotW - peakW) * 0.5, leftGuard), max(leftGuard, rightGuard - peakW))
            let refTop = refY - plotTop >= 14 * scale ? refY - 13 * scale : min(refY + 2 * scale, plotBottom - 12 * scale)
            drawText(peakText, in: CGRect(x: peakX, y: refTop, width: peakW, height: 12 * scale), font: peakFont, color: palette.chartRefLine, alignment: .center, verticallyCentered: true)
        }

        let points = frameState.chartPoints
        guard points.count >= 2, frameState.chartProgressBucket >= 0 else { return }
        let maxProgress = Double(frameState.chartProgressBucket) / Double(chartProgressBuckets)
        let visible = points.filter { $0.progress <= maxProgress + 0.005 }
        guard !visible.isEmpty else { return }
        func xFor(_ p: VideoHudRepTelemetryPoint) -> CGFloat {
            plotLeft + CGFloat(min(max(p.progress, 0), 1)) * plotW
        }
        func velYFor(_ p: VideoHudRepTelemetryPoint) -> CGFloat {
            plotTop + CGFloat(min(max((maxVel - p.velocityMps) / velSpan, 0), 1)) * plotH
        }
        func posYFor(_ p: VideoHudRepTelemetryPoint) -> CGFloat {
            plotBottom - CGFloat(min(max(p.normalizedPosition, 0), 1)) * plotH
        }

        let velPath = CGMutablePath()
        let posPath = CGMutablePath()
        let fillPath = CGMutablePath()
        let first = visible[0]
        velPath.move(to: CGPoint(x: xFor(first), y: velYFor(first)))
        posPath.move(to: CGPoint(x: xFor(first), y: posYFor(first)))
        fillPath.move(to: CGPoint(x: xFor(first), y: zeroY))
        fillPath.addLine(to: CGPoint(x: xFor(first), y: velYFor(first)))
        for point in visible.dropFirst() {
            let x = xFor(point)
            velPath.addLine(to: CGPoint(x: x, y: velYFor(point)))
            posPath.addLine(to: CGPoint(x: x, y: posYFor(point)))
            fillPath.addLine(to: CGPoint(x: x, y: velYFor(point)))
        }
        let last = visible[visible.count - 1]
        fillPath.addLine(to: CGPoint(x: xFor(last), y: zeroY))
        fillPath.closeSubpath()

        context.saveGState()
        context.addPath(fillPath)
        context.setFillColor(palette.chartVelFill.cgColor)
        context.fillPath()
        context.addPath(posPath)
        context.setStrokeColor(palette.chartPosLine.cgColor)
        context.setLineWidth(max(2.0 * scale, 1.4))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        context.addPath(velPath)
        context.setStrokeColor(palette.chartVelLine.cgColor)
        context.setLineWidth(max(2.8 * scale, 2))
        context.strokePath()
        let lastX = xFor(last)
        context.setStrokeColor(palette.chartZeroLine.cgColor)
        context.setLineWidth(max(scale, 1))
        context.move(to: CGPoint(x: lastX, y: plotTop))
        context.addLine(to: CGPoint(x: lastX, y: plotBottom))
        context.strokePath()
        let posDot = CGRect(x: lastX - 3.6 * scale, y: posYFor(last) - 3.6 * scale, width: 7.2 * scale, height: 7.2 * scale)
        palette.chartPosLine.setFill()
        UIBezierPath(ovalIn: posDot).fill()
        let velDot = CGRect(x: lastX - 4.8 * scale, y: velYFor(last) - 4.8 * scale, width: 9.6 * scale, height: 9.6 * scale)
        palette.chartVelLine.setFill()
        UIBezierPath(ovalIn: velDot).fill()
        palette.chartDotHalo.setStroke()
        let halo = UIBezierPath(ovalIn: velDot)
        halo.lineWidth = max(1.6 * scale, 1)
        halo.stroke()
        context.restoreGState()
    }

    // MARK: - Text helpers

    private static func textWidth(_ text: String, font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func fittedFont(_ text: String, maxWidth: CGFloat, base: CGFloat, min minSize: CGFloat, weight: UIFont.Weight = .bold) -> UIFont {
        var size = base
        while size > minSize, textWidth(text, font: .systemFont(ofSize: size, weight: weight)) > maxWidth {
            size -= 1.0
        }
        return .systemFont(ofSize: max(size, minSize), weight: weight)
    }

    private static func drawText(
        _ text: String, in rect: CGRect, font: UIFont, color: UIColor,
        alignment: NSTextAlignment, verticallyCentered: Bool = false
    ) {
        guard rect.width > 0, rect.height > 0, !text.isEmpty else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let measured = attributed.boundingRect(
            with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            context: nil
        )
        let drawHeight = min(ceil(measured.height) + 1, rect.height)
        let y = verticallyCentered ? rect.minY + (rect.height - drawHeight) / 2 : rect.minY
        attributed.draw(in: CGRect(x: rect.minX, y: y, width: rect.width, height: drawHeight))
    }
}
#endif
