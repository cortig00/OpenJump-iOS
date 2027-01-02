#if os(iOS)
import UIKit
import OpenJumpCore

/// Reusable CoreGraphics drawing library for print-grade OpenJump PDF reports.
enum ReportVisualDrawers {
    // MARK: - Helpers

    private static func fillRounded(
        _ cg: CGContext,
        rect: CGRect,
        radius: CGFloat,
        fill: UIColor,
        stroke: UIColor? = nil,
        lineWidth: CGFloat = 0.75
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

    private static func drawString(
        _ text: String,
        in rect: CGRect,
        font: UIFont,
        color: UIColor,
        alignment: NSTextAlignment = .left,
        lineBreak: NSLineBreakMode = .byTruncatingTail
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = lineBreak
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style,
        ]
        NSAttributedString(string: text, attributes: attrs).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
    }

    private static func fitFont(
        _ text: String,
        maxWidth: CGFloat,
        startSize: CGFloat,
        minSize: CGFloat,
        weight: UIFont.Weight,
        monospaced: Bool = true
    ) -> UIFont {
        var size = startSize
        while size > minSize {
            let font = monospaced
                ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                : UIFont.systemFont(ofSize: size, weight: weight)
            let w = (text as NSString).size(withAttributes: [.font: font]).width
            if w <= maxWidth { return font }
            size -= 0.75
        }
        return monospaced
            ? UIFont.monospacedDigitSystemFont(ofSize: minSize, weight: weight)
            : UIFont.systemFont(ofSize: minSize, weight: weight)
    }

    private static func formatAxisValue(_ value: Double, span: Double, locale: Locale) -> String {
        let absVal = max(abs(value), abs(span))
        let decimals: Int
        if absVal >= 50 { decimals = 0 }
        else if absVal >= 10 { decimals = 1 }
        else { decimals = 2 }
        return value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }

    private static func sampleTickIndices(count: Int, maxTicks: Int = 6) -> [Int] {
        guard count > 0 else { return [] }
        if count <= maxTicks { return Array(0..<count) }
        var indices: [Int] = []
        let last = count - 1
        for i in 0..<maxTicks {
            let idx = Int((Double(i) / Double(maxTicks - 1) * Double(last)).rounded())
            if indices.last != idx { indices.append(idx) }
        }
        if indices.last != last { indices.append(last) }
        return indices
    }

    private static func drawBrandMark(
        in cg: CGContext,
        rect: CGRect,
        brandLogo: UIImage?,
        darkSurface: Bool
    ) {
        if let brandLogo, brandLogo.size.width > 0, brandLogo.size.height > 0 {
            if darkSurface {
                fillRounded(cg, rect: rect, radius: 6, fill: UIColor.white.withAlphaComponent(0.95))
            }
            let inset = rect.insetBy(dx: 2.5, dy: 2.5)
            let scale = min(inset.width / brandLogo.size.width, inset.height / brandLogo.size.height)
            let drawW = brandLogo.size.width * scale
            let drawH = brandLogo.size.height * scale
            brandLogo.draw(in: CGRect(
                x: inset.midX - drawW / 2,
                y: inset.midY - drawH / 2,
                width: drawW,
                height: drawH
            ))
        } else {
            drawOpenJumpBrandLogo(in: cg, x: rect.minX, y: rect.minY, side: min(rect.width, rect.height))
        }
    }

    // MARK: - Dispatch

    static func draw(
        visual: ReportVisualItem,
        in cg: CGContext,
        theme: ReportTheme,
        images: [String: UIImage],
        branding: ReportBranding = .empty,
        brandLogo: UIImage? = nil,
        locale: Locale = .current
    ) {
        let rect = CGRect(x: visual.rect.x, y: visual.rect.y, width: visual.rect.width, height: visual.rect.height)
        switch visual.kind {
        case .heroBanner(let banner):
            drawHeroBanner(in: cg, rect: rect, banner: banner, branding: branding, brandLogo: brandLogo, theme: theme)
        case .heroMetric(let metric):
            drawHeroMetric(in: cg, rect: rect, metric: metric, theme: theme)
        case .phaseTimeline(let timeline):
            drawPhaseTimeline(in: cg, rect: rect, timeline: timeline, theme: theme)
        case .kpiRow(let cards, let columns):
            drawKpiRow(in: cg, rect: rect, cards: cards, columns: columns, theme: theme)
        case .barChart(let chart):
            drawBarChart(in: cg, rect: rect, chart: chart, theme: theme, locale: locale)
        case .lineChart(let chart):
            drawLineChart(in: cg, rect: rect, chart: chart, theme: theme, locale: locale)
        case .multiLineChart(let chart):
            drawMultiLineChart(in: cg, rect: rect, chart: chart, theme: theme, locale: locale)
        case .bilateralItem(let item):
            drawBilateralItem(in: cg, rect: rect, item: item, theme: theme)
        case .imageRow(let items, let columns):
            drawImageRow(in: cg, rect: rect, items: items, columns: columns, images: images, theme: theme)
        case .callout(let callout):
            drawCallout(in: cg, rect: rect, callout: callout, theme: theme)
        case .podium(let items):
            drawPodium(in: cg, rect: rect, items: items, theme: theme)
        case .signature(let sig):
            drawSignature(in: cg, rect: rect, signature: sig, theme: theme)
        case .divider:
            drawDivider(in: cg, rect: rect, theme: theme)
        case .tableRowBackground(let isHeader, let isAlternate):
            drawTableRowBackground(in: cg, rect: rect, isHeader: isHeader, isAlternate: isAlternate, theme: theme)
        case .keyValueCardBackground:
            drawKeyValueCardBackground(in: cg, rect: rect, theme: theme)
        }
    }

    // MARK: - Hero Banner

    static func drawHeroBanner(
        in cg: CGContext,
        rect: CGRect,
        banner: ReportHeroBanner,
        branding: ReportBranding = .empty,
        brandLogo: UIImage? = nil,
        theme: ReportTheme
    ) {
        let style = theme.visualStyle
        let usesDarkSurface = (style == .brand)
        cg.saveGState()

        switch style {
        case .modern:
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
            cg.addPath(path.cgPath)
            cg.clip()
            cg.setFillColor(theme.editorialHeroBackground.cgColor)
            cg.fill(rect)
            cg.setFillColor(theme.accent.withAlphaComponent(0.055).cgColor)
            cg.move(to: CGPoint(x: rect.maxX - rect.width * 0.34, y: rect.minY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            cg.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.maxY))
            cg.closePath()
            cg.fillPath()
            cg.setFillColor(theme.accent.cgColor)
            cg.fill(CGRect(x: rect.minX, y: rect.minY, width: 4.5, height: rect.height))
            cg.addPath(path.cgPath)
            cg.setStrokeColor(theme.editorialHeroBorder.cgColor)
            cg.setLineWidth(0.9)
            cg.strokePath()
        case .brand:
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
            cg.addPath(path.cgPath)
            cg.clip()
            cg.setFillColor(theme.brandHeroBackground.cgColor)
            cg.fill(rect)
            cg.setFillColor(UIColor.white.withAlphaComponent(0.06).cgColor)
            cg.move(to: CGPoint(x: rect.maxX - rect.width * 0.32, y: rect.minY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            cg.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.16, y: rect.maxY))
            cg.closePath()
            cg.fillPath()
            cg.setFillColor(theme.accentBright.cgColor)
            cg.fill(CGRect(x: rect.minX, y: rect.minY, width: 5, height: rect.height))
        case .print:
            cg.setFillColor(theme.printHeroBackground.cgColor)
            cg.fill(rect)
            cg.setFillColor(theme.accent.cgColor)
            cg.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2.5))
            cg.setFillColor(theme.border.cgColor)
            cg.fill(CGRect(x: rect.minX, y: rect.maxY - 0.75, width: rect.width, height: 0.75))
        }

        let padX: CGFloat = style == .print ? 4 : 18
        let logoSide: CGFloat = 28
        let rightReserve: CGFloat = logoSide + (style == .print ? 10 : 24)
        let contentX = rect.minX + padX
        var cursorY = rect.minY + 12

        drawBrandMark(
            in: cg,
            rect: CGRect(
                x: rect.maxX - logoSide - (style == .print ? 2 : 14),
                y: rect.minY + 12,
                width: logoSide,
                height: logoSide
            ),
            brandLogo: brandLogo,
            darkSurface: usesDarkSurface
        )

        let maxChipRight = rect.maxX - logoSide - (style == .print ? 10 : 22)
        let orgClean = branding.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let badgeBase = banner.badge.uppercased()
        let badgeText = orgClean.isEmpty ? badgeBase : "\(orgClean.uppercased()) · \(badgeBase)"
        let badgeFont = UIFont.systemFont(ofSize: 7.4, weight: .bold)
        let badgeSize = (badgeText as NSString).size(withAttributes: [.font: badgeFont])
        let hasStatus = (banner.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let maxBadgeWidth = max(40, maxChipRight - contentX - (hasStatus ? 48 : 0))
        let badgeWidth = min(badgeSize.width + 14, maxBadgeWidth)
        let badgeRect = CGRect(x: contentX, y: cursorY, width: badgeWidth, height: 15)
        let badgeFill = usesDarkSurface ? theme.accentBright.withAlphaComponent(0.22) : theme.softBackground(for: .accent)
        let badgeColor = usesDarkSurface ? theme.accentBright : theme.accent
        fillRounded(cg, rect: badgeRect, radius: 7.5, fill: badgeFill)
        drawString(badgeText, in: badgeRect.insetBy(dx: 7, dy: 2.5), font: badgeFont, color: badgeColor, alignment: .center)

        if let status = banner.statusLabel, !status.isEmpty {
            let statusX = badgeRect.maxX + 8
            let availStatusW = maxChipRight - statusX
            if availStatusW >= 32 {
                let statusColor = usesDarkSurface ? theme.statusInkOnDark(for: banner.statusTone) : theme.color(for: banner.statusTone)
                let statusFill = usesDarkSurface ? statusColor.withAlphaComponent(0.2) : theme.softBackground(for: banner.statusTone)
                let sFont = UIFont.systemFont(ofSize: 7.4, weight: .bold)
                let sSize = (status as NSString).size(withAttributes: [.font: sFont])
                let sWidth = min(sSize.width + 14, availStatusW)
                let sRect = CGRect(x: statusX, y: cursorY, width: sWidth, height: 15)
                fillRounded(cg, rect: sRect, radius: 7.5, fill: statusFill)
                drawString(status, in: sRect.insetBy(dx: 7, dy: 2.5), font: sFont, color: statusColor, alignment: .center)
            }
        }
        cursorY += 21

        let maxTitleWidth = rect.width - padX - rightReserve
        let titleFont = fitFont(banner.title, maxWidth: maxTitleWidth, startSize: 20, minSize: 13.5, weight: .bold, monospaced: false)
        drawString(
            banner.title,
            in: CGRect(x: contentX, y: cursorY, width: maxTitleWidth, height: 26),
            font: titleFont,
            color: usesDarkSurface ? theme.white : theme.inkPrimary
        )
        cursorY += 26

        if let subtitle = banner.subtitle, !subtitle.isEmpty {
            drawString(
                subtitle,
                in: CGRect(x: contentX, y: cursorY, width: rect.width - padX * 2, height: 14),
                font: .systemFont(ofSize: 9.8, weight: .medium),
                color: usesDarkSurface ? theme.brandHeroMutedText : theme.inkSecondary
            )
            cursorY += 16
        }

        if !banner.metadata.isEmpty {
            let metaText = banner.metadata.joined(separator: "  ·  ")
            drawString(
                metaText,
                in: CGRect(x: contentX, y: cursorY, width: rect.width - padX * 2, height: 14),
                font: .monospacedDigitSystemFont(ofSize: 8.4, weight: .regular),
                color: usesDarkSurface ? theme.brandHeroMutedText.withAlphaComponent(0.92) : theme.inkMuted
            )
        }
        cg.restoreGState()
    }

    // MARK: - Hero Metric Card

    static func drawHeroMetric(in cg: CGContext, rect: CGRect, metric: ReportHeroMetric, theme: ReportTheme) {
        let toneColor = theme.color(for: metric.tone)
        let bg = theme.visualStyle == .print ? theme.surfaceCard : theme.accent.withAlphaComponent(0.06)
        let stroke = toneColor.withAlphaComponent(0.32)
        fillRounded(cg, rect: rect, radius: 9, fill: bg, stroke: stroke, lineWidth: 0.9)

        cg.saveGState()
        cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 9).cgPath)
        cg.clip()
        cg.setFillColor(toneColor.cgColor)
        cg.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 3.5))
        cg.restoreGState()

        let padX: CGFloat = 14
        let innerW = rect.width - padX * 2
        var cursorY = rect.minY + (metric.compact ? 12 : 16)

        drawString(
            metric.label.uppercased(),
            in: CGRect(x: rect.minX + padX, y: cursorY, width: innerW, height: 13),
            font: .systemFont(ofSize: 8.0, weight: .bold),
            color: theme.inkMuted
        )
        cursorY += metric.compact ? 15 : 22

        let valueMaxH: CGFloat = metric.compact ? 32 : 44
        let startSize: CGFloat = metric.compact ? 28 : 34
        let valueFont = fitFont(metric.value, maxWidth: innerW, startSize: startSize, minSize: 18, weight: .bold)
        drawString(
            metric.value,
            in: CGRect(x: rect.minX + padX, y: cursorY, width: innerW, height: valueMaxH),
            font: valueFont,
            color: toneColor
        )
        cursorY += metric.compact ? 33 : 44

        if let uncertainty = metric.uncertainty, !uncertainty.isEmpty {
            let uFont = UIFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
            let uSize = (uncertainty as NSString).size(withAttributes: [.font: uFont])
            let pill = CGRect(x: rect.minX + padX, y: cursorY, width: min(innerW, uSize.width + 12), height: 16)
            fillRounded(cg, rect: pill, radius: 8, fill: theme.white, stroke: theme.border, lineWidth: 0.6)
            drawString(uncertainty, in: pill.insetBy(dx: 6, dy: 2.5), font: uFont, color: theme.inkSecondary, alignment: .center)
            cursorY += 22
        }

        if let subtitle = metric.subtitle, !subtitle.isEmpty {
            drawString(
                subtitle,
                in: CGRect(x: rect.minX + padX, y: cursorY, width: innerW, height: 14),
                font: .monospacedDigitSystemFont(ofSize: 8.8, weight: .medium),
                color: theme.inkSecondary
            )
            cursorY += 18
        }

        if !metric.badges.isEmpty {
            var bx = rect.minX + padX
            var by = metric.compact ? cursorY : max(cursorY + 2, rect.maxY - 46)
            let bFont = UIFont.systemFont(ofSize: 7.4, weight: .bold)
            var rowCount = 1
            for badge in metric.badges.prefix(4) {
                let textSize = (badge.text as NSString).size(withAttributes: [.font: bFont])
                let pillW = min(innerW, textSize.width + 12)
                if bx + pillW > rect.maxX - padX && bx > rect.minX + padX {
                    if rowCount >= 2 || by + 32 > rect.maxY { break }
                    bx = rect.minX + padX
                    by += 18
                    rowCount += 1
                }
                let pill = CGRect(x: bx, y: by, width: pillW, height: 15)
                fillRounded(cg, rect: pill, radius: 7.5, fill: theme.softBackground(for: badge.tone))
                drawString(badge.text, in: pill.insetBy(dx: 5, dy: 2.5), font: bFont, color: theme.color(for: badge.tone), alignment: .center)
                bx += pillW + 6
            }
        }
    }

    // MARK: - Phase Timeline Diagram

    static func drawPhaseTimeline(in cg: CGContext, rect: CGRect, timeline: ReportPhaseTimeline, theme: ReportTheme) {
        fillRounded(cg, rect: rect, radius: 8, fill: theme.white, stroke: theme.border, lineWidth: 0.8)
        let padX: CGFloat = 14
        let subW = timeline.subtitle.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 7.8)]).width + 8 } ?? 0
        drawString(
            timeline.title,
            in: CGRect(x: rect.minX + padX, y: rect.minY + 9, width: max(40, rect.width - padX * 2 - subW), height: 13),
            font: .systemFont(ofSize: 9.6, weight: .bold),
            color: theme.inkPrimary
        )
        if let subtitle = timeline.subtitle, !subtitle.isEmpty {
            drawString(
                subtitle,
                in: CGRect(x: rect.maxX - padX - subW, y: rect.minY + 10, width: subW, height: 12),
                font: .monospacedDigitSystemFont(ofSize: 7.8, weight: .medium),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        let barRect = CGRect(x: rect.minX + padX, y: rect.minY + 29, width: rect.width - padX * 2, height: 22)
        let totalFrac = max(timeline.phases.reduce(0.0) { $0 + max(0.01, $1.fraction) }, 1e-6)
        let gap: CGFloat = timeline.phases.count > 1 ? 2.5 : 0
        let usableW = max(20, barRect.width - gap * CGFloat(max(0, timeline.phases.count - 1)))

        var curX = barRect.minX
        for phase in timeline.phases {
            let w = max(14, usableW * CGFloat(max(0.01, phase.fraction) / totalFrac))
            let segRect = CGRect(x: curX, y: barRect.minY, width: min(w, barRect.maxX - curX), height: barRect.height)
            fillRounded(cg, rect: segRect, radius: 5, fill: theme.color(for: phase.tone))
            let fullLabel = "\(phase.label) · \(phase.durationText)"
            if segRect.width >= 88 {
                drawString(
                    fullLabel,
                    in: segRect.insetBy(dx: 4, dy: 5.5),
                    font: .monospacedDigitSystemFont(ofSize: 7.4, weight: .bold),
                    color: theme.white,
                    alignment: .center
                )
            } else if segRect.width >= 42 {
                drawString(
                    phase.durationText,
                    in: segRect.insetBy(dx: 2, dy: 5.5),
                    font: .monospacedDigitSystemFont(ofSize: 7.2, weight: .bold),
                    color: theme.white,
                    alignment: .center
                )
            }
            curX += w + gap
        }

        // Milestone markers beneath bar.
        let tickY = barRect.maxY + 2
        var lastRight: CGFloat = -999
        let ordered = timeline.markers.sorted { $0.position < $1.position }
        for (idx, marker) in ordered.enumerated() {
            let x = barRect.minX + CGFloat(marker.position) * barRect.width
            cg.setFillColor(theme.inkMuted.cgColor)
            cg.fill(CGRect(x: x - 0.6, y: tickY, width: 1.2, height: 6))

            let labelW: CGFloat = 86
            let align: NSTextAlignment
            let textX: CGFloat
            if idx == 0 && marker.position < 0.15 {
                textX = barRect.minX
                align = .left
            } else if idx == ordered.count - 1 && marker.position > 0.85 {
                textX = barRect.maxX - labelW
                align = .right
            } else {
                textX = min(max(x - labelW / 2, barRect.minX), barRect.maxX - labelW)
                align = .center
            }
            if textX < lastRight + 2 { continue }
            drawString(
                marker.label,
                in: CGRect(x: textX, y: tickY + 7, width: labelW, height: 10),
                font: .systemFont(ofSize: 7.1, weight: .semibold),
                color: theme.inkPrimary,
                alignment: align
            )
            drawString(
                marker.detailText,
                in: CGRect(x: textX, y: tickY + 17, width: labelW, height: 10),
                font: .monospacedDigitSystemFont(ofSize: 6.7, weight: .regular),
                color: theme.inkMuted,
                alignment: align
            )
            lastRight = textX + labelW
        }
    }

    // MARK: - KPI Card Row

    static func drawKpiRow(
        in cg: CGContext,
        rect: CGRect,
        cards: [ReportMetricCard],
        columns: Int,
        theme: ReportTheme
    ) {
        let cols = max(1, columns)
        let gap: CGFloat = 8
        let cardW = (rect.width - gap * CGFloat(cols - 1)) / CGFloat(cols)

        for (index, card) in cards.enumerated() {
            let cardRect = CGRect(
                x: rect.minX + CGFloat(index) * (cardW + gap),
                y: rect.minY,
                width: cardW,
                height: rect.height
            )
            let toneColor = theme.color(for: card.tone)
            let fill = card.tone == .accent ? theme.accent.withAlphaComponent(0.07) : theme.surfaceCard
            let stroke = card.tone == .accent ? theme.accent.withAlphaComponent(0.32) : theme.border
            fillRounded(cg, rect: cardRect, radius: 7, fill: fill, stroke: stroke, lineWidth: 0.75)

            cg.saveGState()
            cg.addPath(UIBezierPath(roundedRect: cardRect, cornerRadius: 7).cgPath)
            cg.clip()
            cg.setFillColor(toneColor.cgColor)
            cg.fill(CGRect(x: cardRect.minX, y: cardRect.minY, width: cardRect.width, height: 2.5))
            cg.restoreGState()

            let inner = cardRect.insetBy(dx: 9, dy: 7)
            // Up to 2 wrapped lines so localized labels never truncate aggressively.
            drawString(
                card.label.uppercased(),
                in: CGRect(x: inner.minX, y: inner.minY + 1, width: inner.width, height: 19),
                font: .systemFont(ofSize: 6.7, weight: .bold),
                color: theme.inkMuted,
                lineBreak: .byWordWrapping
            )
            let valueFont = fitFont(card.value, maxWidth: inner.width, startSize: 15.5, minSize: 10.0, weight: .bold)
            drawString(
                card.value,
                in: CGRect(x: inner.minX, y: inner.minY + 21, width: inner.width, height: 21),
                font: valueFont,
                color: card.tone == .neutral ? theme.inkPrimary : toneColor
            )

            let bottomY = inner.maxY - 12
            var detailMaxW = inner.width
            if let badge = card.deltaBadge, !badge.isEmpty {
                let dTone = card.deltaTone ?? .neutral
                let bFont = UIFont.monospacedDigitSystemFont(ofSize: 6.6, weight: .bold)
                let bSize = (badge as NSString).size(withAttributes: [.font: bFont])
                let pillW = min(inner.width * 0.62, bSize.width + 8)
                let pillRect = CGRect(x: inner.maxX - pillW, y: bottomY - 1, width: pillW, height: 12)
                fillRounded(cg, rect: pillRect, radius: 6, fill: theme.softBackground(for: dTone))
                drawString(badge, in: pillRect.insetBy(dx: 3, dy: 1.5), font: bFont, color: theme.color(for: dTone), alignment: .center)
                detailMaxW = max(0, inner.width - pillW - 4)
            }
            if let detail = card.detail, !detail.isEmpty, detailMaxW >= 20 {
                drawString(
                    detail,
                    in: CGRect(x: inner.minX, y: bottomY, width: detailMaxW, height: 11),
                    font: .systemFont(ofSize: 7.2, weight: .regular),
                    color: theme.inkSecondary
                )
            }
        }
    }

    // MARK: - Bar Chart (Vertical & Horizontal)

    static func drawBarChart(in cg: CGContext, rect: CGRect, chart: ReportBarChart, theme: ReportTheme, locale: Locale = .current) {
        if chart.orientation == .horizontal {
            drawHorizontalBarChart(in: cg, rect: rect, chart: chart, theme: theme, locale: locale)
            return
        }
        drawVerticalBarChart(in: cg, rect: rect, chart: chart, theme: theme, locale: locale)
    }

    private static func drawVerticalBarChart(in cg: CGContext, rect: CGRect, chart: ReportBarChart, theme: ReportTheme, locale: Locale) {
        fillRounded(cg, rect: rect, radius: 8, fill: theme.white, stroke: theme.border, lineWidth: 0.8)

        let padX: CGFloat = 14
        let headerY = rect.minY + 10
        let subWidth = chart.subtitle.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 8)]).width + 8 } ?? 0
        drawString(
            chart.title,
            in: CGRect(x: rect.minX + padX, y: headerY, width: max(40, rect.width - padX * 2 - subWidth), height: 14),
            font: .systemFont(ofSize: 9.8, weight: .bold),
            color: theme.inkPrimary
        )
        if let subtitle = chart.subtitle, !subtitle.isEmpty {
            drawString(
                subtitle,
                in: CGRect(x: rect.maxX - padX - subWidth, y: headerY + 1, width: subWidth, height: 12),
                font: .systemFont(ofSize: 8, weight: .regular),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        let plotRect = CGRect(
            x: rect.minX + padX + 30,
            y: rect.minY + 34,
            width: rect.width - padX * 2 - 34,
            height: rect.height - 58
        )
        guard plotRect.width > 20, plotRect.height > 20, !chart.items.isEmpty else { return }

        let maxRaw = max(
            chart.items.map { max(0, $0.value) }.max() ?? 1,
            max(chart.referenceValue ?? 0, chart.secondaryReferenceValue ?? 0)
        )
        let maxVal = max(maxRaw * 1.18, 0.1)

        // Horizontal gridlines.
        for step in 0...3 {
            let frac = CGFloat(step) / 3.0
            let y = plotRect.maxY - frac * plotRect.height
            cg.saveGState()
            cg.setStrokeColor((step == 0 ? theme.border : theme.gridLine).cgColor)
            cg.setLineWidth(step == 0 ? 0.9 : 0.6)
            if step > 0 { cg.setLineDash(phase: 0, lengths: [3, 3]) }
            cg.move(to: CGPoint(x: plotRect.minX, y: y))
            cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            cg.strokePath()
            cg.restoreGState()

            let tickVal = maxVal * Double(frac)
            let tickStr = formatAxisValue(tickVal, span: maxVal, locale: locale)
            drawString(
                tickStr,
                in: CGRect(x: rect.minX + 4, y: y - 5, width: 36, height: 10),
                font: .monospacedDigitSystemFont(ofSize: 6.8, weight: .regular),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        // Bars.
        let count = chart.items.count
        let slotW = plotRect.width / CGFloat(count)
        let barW = min(28.0, max(6.0, slotW * 0.62))
        for (i, item) in chart.items.enumerated() {
            let clamped = max(0, min(item.value, maxVal))
            let barH = max(2, plotRect.height * CGFloat(clamped / maxVal))
            let cx = plotRect.minX + slotW * (CGFloat(i) + 0.5)
            let barRect = CGRect(x: cx - barW / 2, y: plotRect.maxY - barH, width: barW, height: barH)
            let path = UIBezierPath(roundedRect: barRect, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: 3, height: 3))
            cg.saveGState()
            cg.addPath(path.cgPath)
            cg.setFillColor(theme.color(for: item.tone).cgColor)
            cg.fillPath()
            cg.restoreGState()

            if count <= 14 {
                drawString(
                    item.valueText,
                    in: CGRect(x: cx - slotW / 2, y: barRect.minY - 11, width: slotW, height: 10),
                    font: .monospacedDigitSystemFont(ofSize: 6.4, weight: .semibold),
                    color: theme.inkSecondary,
                    alignment: .center
                )
            }
            if count <= 20 || i.isMultiple(of: 2) || i == count - 1 {
                drawString(
                    item.label,
                    in: CGRect(x: cx - slotW / 2, y: plotRect.maxY + 4, width: slotW, height: 12),
                    font: .monospacedDigitSystemFont(ofSize: 7.0, weight: .medium),
                    color: theme.inkMuted,
                    alignment: .center
                )
            }
        }

        func drawHorizontalRef(_ ref: Double, label: String?, tone: ReportTone, alignLeft: Bool) {
            let refY = plotRect.maxY - plotRect.height * CGFloat(min(ref, maxVal) / maxVal)
            let color = theme.color(for: tone)
            cg.saveGState()
            cg.setStrokeColor(color.cgColor)
            cg.setLineWidth(1.15)
            cg.setLineDash(phase: 0, lengths: [4, 3])
            cg.move(to: CGPoint(x: plotRect.minX, y: refY))
            cg.addLine(to: CGPoint(x: plotRect.maxX, y: refY))
            cg.strokePath()
            cg.restoreGState()

            if let label, !label.isEmpty {
                let font = UIFont.monospacedDigitSystemFont(ofSize: 6.4, weight: .bold)
                let size = (label as NSString).size(withAttributes: [.font: font])
                let pillW = size.width + 8
                let pillX = alignLeft ? plotRect.minX + 2 : plotRect.maxX - pillW - 2
                let pillY = alignLeft ? min(plotRect.maxY - 12, refY + 2) : max(plotRect.minY, refY - 13)
                let pill = CGRect(x: pillX, y: pillY, width: pillW, height: 11)
                fillRounded(cg, rect: pill, radius: 5.5, fill: color)
                drawString(label, in: pill.insetBy(dx: 4, dy: 1.5), font: font, color: theme.white, alignment: .center)
            }
        }

        if let ref = chart.referenceValue, ref > 0 {
            drawHorizontalRef(ref, label: chart.referenceLabel, tone: .accent, alignLeft: false)
        }
        if let secRef = chart.secondaryReferenceValue, secRef > 0 {
            drawHorizontalRef(secRef, label: chart.secondaryReferenceLabel, tone: chart.secondaryReferenceTone, alignLeft: true)
        }
    }

    private static func drawHorizontalBarChart(in cg: CGContext, rect: CGRect, chart: ReportBarChart, theme: ReportTheme, locale: Locale) {
        fillRounded(cg, rect: rect, radius: 8, fill: theme.white, stroke: theme.border, lineWidth: 0.8)
        let padX: CGFloat = 14
        let headerY = rect.minY + 10
        let subW = chart.subtitle.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 8)]).width + 8 } ?? 0
        drawString(
            chart.title,
            in: CGRect(x: rect.minX + padX, y: headerY, width: max(40, rect.width - padX * 2 - subW), height: 14),
            font: .systemFont(ofSize: 9.8, weight: .bold),
            color: theme.inkPrimary
        )
        if let subtitle = chart.subtitle, !subtitle.isEmpty {
            drawString(
                subtitle,
                in: CGRect(x: rect.maxX - padX - subW, y: headerY + 1, width: subW, height: 12),
                font: .systemFont(ofSize: 8, weight: .regular),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        guard !chart.items.isEmpty else { return }
        let labelColW = min(142, rect.width * 0.29)
        let valueColW: CGFloat = chart.items.contains(where: { $0.secondaryText?.isEmpty == false }) ? 96 : 64
        let barAreaX = rect.minX + padX + labelColW + 8
        let barAreaW = max(60, rect.width - padX * 2 - labelColW - valueColW - 16)
        let hasRef = (chart.referenceValue ?? 0) > 0 || (chart.secondaryReferenceValue ?? 0) > 0
        let rowsTopY = rect.minY + (hasRef ? 42 : 30)
        let rowStep = min(24.0, max(16.0, (rect.maxY - rowsTopY - 12) / CGFloat(chart.items.count)))
        let barH = min(11.0, max(7.0, rowStep * 0.52))

        let maxRaw = max(
            chart.items.map { max(0, $0.value) }.max() ?? 1,
            max(chart.referenceValue ?? 0, chart.secondaryReferenceValue ?? 0)
        )
        let maxVal = max(maxRaw * 1.08, 0.1)

        // Draw rows.
        for (i, item) in chart.items.enumerated() {
            let cy = rowsTopY + rowStep * (CGFloat(i) + 0.5)
            drawString(
                item.label,
                in: CGRect(x: rect.minX + padX, y: cy - 6, width: labelColW, height: 12),
                font: .systemFont(ofSize: 8.1, weight: .medium),
                color: theme.inkPrimary,
                alignment: .left
            )

            let trackRect = CGRect(x: barAreaX, y: cy - barH / 2, width: barAreaW, height: barH)
            fillRounded(cg, rect: trackRect, radius: barH / 2, fill: theme.surfaceCard)

            let clamped = max(0, min(item.value, maxVal))
            let fillW = max(3, barAreaW * CGFloat(clamped / maxVal))
            let fillRect = CGRect(x: barAreaX, y: cy - barH / 2, width: fillW, height: barH)
            fillRounded(cg, rect: fillRect, radius: barH / 2, fill: theme.color(for: item.tone))

            let valX = barAreaX + barAreaW + 8
            if let sec = item.secondaryText, !sec.isEmpty {
                drawString(
                    item.valueText,
                    in: CGRect(x: valX, y: cy - 6, width: 54, height: 12),
                    font: .monospacedDigitSystemFont(ofSize: 7.9, weight: .semibold),
                    color: theme.inkPrimary,
                    alignment: .right
                )
                drawString(
                    sec,
                    in: CGRect(x: valX + 56, y: cy - 5.5, width: 38, height: 11),
                    font: .monospacedDigitSystemFont(ofSize: 6.9, weight: .semibold),
                    color: theme.inkMuted,
                    alignment: .right
                )
            } else {
                drawString(
                    item.valueText,
                    in: CGRect(x: valX, y: cy - 6, width: valueColW, height: 12),
                    font: .monospacedDigitSystemFont(ofSize: 8.0, weight: .semibold),
                    color: theme.inkPrimary,
                    alignment: .right
                )
            }
        }

        // Vertical reference line(s) across all bars.
        func drawVerticalRef(_ ref: Double, label: String?, tone: ReportTone) {
            let refX = barAreaX + barAreaW * CGFloat(min(ref, maxVal) / maxVal)
            let color = theme.color(for: tone)
            let lineTop = rowsTopY - 2
            let lineBottom = rowsTopY + rowStep * CGFloat(chart.items.count)
            cg.saveGState()
            cg.setStrokeColor(color.cgColor)
            cg.setLineWidth(1.2)
            cg.setLineDash(phase: 0, lengths: [3, 2.5])
            cg.move(to: CGPoint(x: refX, y: lineTop))
            cg.addLine(to: CGPoint(x: refX, y: lineBottom))
            cg.strokePath()
            cg.restoreGState()

            if let label, !label.isEmpty {
                let font = UIFont.monospacedDigitSystemFont(ofSize: 6.4, weight: .bold)
                let size = (label as NSString).size(withAttributes: [.font: font])
                let pillW = size.width + 8
                let pillX = min(max(barAreaX, refX - pillW / 2), barAreaX + barAreaW - pillW)
                let pill = CGRect(x: pillX, y: lineTop - 13, width: pillW, height: 11)
                fillRounded(cg, rect: pill, radius: 5.5, fill: color)
                drawString(label, in: pill.insetBy(dx: 4, dy: 1.5), font: font, color: theme.white, alignment: .center)
            }
        }

        if let ref = chart.referenceValue, ref > 0 {
            drawVerticalRef(ref, label: chart.referenceLabel, tone: .accent)
        }
        if let secRef = chart.secondaryReferenceValue, secRef > 0 {
            drawVerticalRef(secRef, label: chart.secondaryReferenceLabel, tone: chart.secondaryReferenceTone)
        }
    }

    // MARK: - Line / Scatter Chart

    static func drawLineChart(in cg: CGContext, rect: CGRect, chart: ReportLineChart, theme: ReportTheme, locale: Locale = .current) {
        fillRounded(cg, rect: rect, radius: 8, fill: theme.white, stroke: theme.border, lineWidth: 0.8)

        let padX: CGFloat = 14
        let labeledSegments = chart.segments.filter { ($0.label?.isEmpty == false) }
        var plotTopOffset: CGFloat = 34

        if !labeledSegments.isEmpty {
            // Title on left, compact legend on a second line if needed so zero overlap ever happens.
            drawString(
                chart.title,
                in: CGRect(x: rect.minX + padX, y: rect.minY + 9, width: rect.width - padX * 2, height: 13),
                font: .systemFont(ofSize: 9.8, weight: .bold),
                color: theme.inkPrimary
            )
            var lx = rect.minX + padX
            let ly = rect.minY + 25
            let lFont = UIFont.systemFont(ofSize: 6.9, weight: .semibold)
            for seg in labeledSegments {
                guard let label = seg.label else { continue }
                let size = (label as NSString).size(withAttributes: [.font: lFont])
                if lx + 15 + size.width > rect.maxX - padX && lx > rect.minX + padX { break }
                cg.saveGState()
                cg.setStrokeColor(theme.color(for: seg.tone).cgColor)
                cg.setLineWidth(1.6)
                if seg.dashed { cg.setLineDash(phase: 0, lengths: [3, 2]) }
                cg.move(to: CGPoint(x: lx, y: ly + 4.5))
                cg.addLine(to: CGPoint(x: lx + 12, y: ly + 4.5))
                cg.strokePath()
                cg.restoreGState()
                lx += 15
                drawString(label, in: CGRect(x: lx, y: ly, width: min(size.width + 2, max(10, rect.maxX - padX - lx)), height: 10), font: lFont, color: theme.inkSecondary)
                lx += size.width + 12
            }
            plotTopOffset = 50
        } else {
            let subW = chart.subtitle.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 8)]).width + 8 } ?? 0
            drawString(
                chart.title,
                in: CGRect(x: rect.minX + padX, y: rect.minY + 10, width: max(40, rect.width - padX * 2 - subW), height: 14),
                font: .systemFont(ofSize: 9.8, weight: .bold),
                color: theme.inkPrimary
            )
            if let subtitle = chart.subtitle, !subtitle.isEmpty {
                drawString(
                    subtitle,
                    in: CGRect(x: rect.maxX - padX - subW, y: rect.minY + 11, width: subW, height: 12),
                    font: .systemFont(ofSize: 8, weight: .regular),
                    color: theme.inkMuted,
                    alignment: .right
                )
            }
        }

        let plotRect = CGRect(
            x: rect.minX + 48,
            y: rect.minY + plotTopOffset,
            width: rect.width - 64,
            height: rect.height - plotTopOffset - 30
        )
        guard plotRect.width > 30, plotRect.height > 30 else { return }

        var allX = chart.points.map(\.x)
        var allY = chart.points.map(\.y)
        for seg in chart.segments {
            allX.append(seg.x1); allX.append(seg.x2)
            allY.append(seg.y1); allY.append(seg.y2)
        }
        if let band = chart.referenceBand {
            allY.append(band.minY); allY.append(band.maxY)
        }
        guard let rawMinX = allX.min(), let rawMaxX = allX.max(),
              let rawMinY = allY.min(), let rawMaxY = allY.max() else { return }

        let spanX = max(rawMaxX - rawMinX, 1e-3)
        let spanY = max(rawMaxY - rawMinY, 1e-3)
        let minX = rawMinX - spanX * 0.04
        let maxX = rawMaxX + spanX * 0.04
        let minY = rawMinY - spanY * 0.08
        let maxY = rawMaxY + spanY * 0.14

        func mapPoint(_ x: Double, _ y: Double) -> CGPoint {
            let fx = (x - minX) / max(maxX - minX, 1e-6)
            let fy = (y - minY) / max(maxY - minY, 1e-6)
            return CGPoint(
                x: plotRect.minX + CGFloat(fx) * plotRect.width,
                y: plotRect.maxY - CGFloat(fy) * plotRect.height
            )
        }

        // Reference band (behind gridlines).
        if let band = chart.referenceBand {
            let yTop = mapPoint(minX, max(band.minY, band.maxY)).y
            let yBot = mapPoint(minX, min(band.minY, band.maxY)).y
            let bandRect = CGRect(x: plotRect.minX, y: max(plotRect.minY, yTop), width: plotRect.width, height: max(2, min(plotRect.maxY, yBot) - max(plotRect.minY, yTop)))
            cg.saveGState()
            cg.setFillColor(theme.softBackground(for: band.tone).cgColor)
            cg.fill(bandRect)
            cg.restoreGState()
            if let label = band.label, !label.isEmpty {
                drawString(
                    label,
                    in: CGRect(x: plotRect.maxX - 90, y: bandRect.minY + 1, width: 86, height: 9),
                    font: .systemFont(ofSize: 6.2, weight: .bold),
                    color: theme.color(for: band.tone),
                    alignment: .right
                )
            }
        }

        // Horizontal gridlines & Y ticks.
        for step in 0...3 {
            let f = CGFloat(step) / 3.0
            let y = plotRect.maxY - f * plotRect.height
            cg.saveGState()
            cg.setStrokeColor((step == 0 ? theme.border : theme.gridLine).cgColor)
            cg.setLineWidth(step == 0 ? 0.9 : 0.6)
            if step > 0 { cg.setLineDash(phase: 0, lengths: [3, 3]) }
            cg.move(to: CGPoint(x: plotRect.minX, y: y))
            cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            cg.strokePath()
            cg.restoreGState()

            let valY = minY + (maxY - minY) * Double(f)
            let labelY = formatAxisValue(valY, span: maxY - minY, locale: locale)
            drawString(
                labelY,
                in: CGRect(x: rect.minX + 4, y: y - 5, width: 40, height: 10),
                font: .monospacedDigitSystemFont(ofSize: 6.8, weight: .regular),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        // X ticks: use explicit labels (e.g. formatted dates) when provided.
        if let xLabels = chart.xTickLabels, !xLabels.isEmpty {
            let maxXTicks = max(2, min(6, Int(plotRect.width / 54)))
            let idxs = sampleTickIndices(count: xLabels.count, maxTicks: maxXTicks)
            for idx in idxs {
                let frac = xLabels.count == 1 ? 0.5 : CGFloat(idx) / CGFloat(xLabels.count - 1)
                let x = plotRect.minX + frac * plotRect.width
                let clampedX = min(max(x - 24, plotRect.minX - 6), plotRect.maxX - 42)
                drawString(
                    xLabels[idx],
                    in: CGRect(x: clampedX, y: plotRect.maxY + 3, width: 48, height: 10),
                    font: .monospacedDigitSystemFont(ofSize: 6.6, weight: .regular),
                    color: theme.inkMuted,
                    alignment: .center
                )
            }
        } else {
            for step in 0...3 {
                let f = CGFloat(step) / 3.0
                let x = plotRect.minX + f * plotRect.width
                let valX = minX + (maxX - minX) * Double(f)
                let labelX = formatAxisValue(valX, span: maxX - minX, locale: locale)
                drawString(
                    labelX,
                    in: CGRect(x: x - 18, y: plotRect.maxY + 3, width: 36, height: 10),
                    font: .monospacedDigitSystemFont(ofSize: 6.8, weight: .regular),
                    color: theme.inkMuted,
                    alignment: .center
                )
            }
        }

        // Axis labels.
        drawString(
            chart.xAxisLabel,
            in: CGRect(x: plotRect.minX, y: rect.maxY - 14, width: plotRect.width, height: 11),
            font: .systemFont(ofSize: 7.1, weight: .semibold),
            color: theme.inkSecondary,
            alignment: .center
        )
        drawString(
            chart.yAxisLabel,
            in: CGRect(x: rect.minX + padX, y: plotRect.minY - 11, width: 100, height: 9),
            font: .systemFont(ofSize: 6.7, weight: .semibold),
            color: theme.inkMuted
        )

        // Segments (regression / optimal slope / mean line).
        cg.saveGState()
        cg.clip(to: plotRect.insetBy(dx: -2, dy: -2))
        for seg in chart.segments {
            let p1 = mapPoint(seg.x1, seg.y1)
            let p2 = mapPoint(seg.x2, seg.y2)
            cg.saveGState()
            cg.setStrokeColor(theme.color(for: seg.tone).cgColor)
            cg.setLineWidth(seg.dashed ? 1.35 : 2.0)
            if seg.dashed { cg.setLineDash(phase: 0, lengths: [5, 3]) }
            cg.move(to: p1)
            cg.addLine(to: p2)
            cg.strokePath()
            cg.restoreGState()
        }

        // Connected line + soft area fill.
        if chart.connectPoints && chart.points.count >= 2 {
            let mapped = chart.points.map { mapPoint($0.x, $0.y) }
            let areaPath = CGMutablePath()
            areaPath.move(to: CGPoint(x: mapped[0].x, y: plotRect.maxY))
            for p in mapped { areaPath.addLine(to: p) }
            areaPath.addLine(to: CGPoint(x: mapped.last!.x, y: plotRect.maxY))
            areaPath.closeSubpath()
            cg.addPath(areaPath)
            cg.setFillColor(theme.accent.withAlphaComponent(0.11).cgColor)
            cg.fillPath()

            let linePath = CGMutablePath()
            linePath.move(to: mapped[0])
            for p in mapped.dropFirst() { linePath.addLine(to: p) }
            cg.addPath(linePath)
            cg.setStrokeColor(theme.accent.cgColor)
            cg.setLineWidth(2.0)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            cg.strokePath()
        }
        cg.restoreGState()

        // Scatter points with bounding-box label collision avoidance.
        var placedLabels: [CGRect] = []
        for pt in chart.points {
            let p = mapPoint(pt.x, pt.y)
            let r: CGFloat = 3.8
            let dot = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            cg.setFillColor(theme.accent.cgColor)
            cg.fillEllipse(in: dot)
            cg.setStrokeColor(theme.white.cgColor)
            cg.setLineWidth(1.4)
            cg.strokeEllipse(in: dot)
            if let label = pt.label, !label.isEmpty {
                let lw: CGFloat = 50
                let lh: CGFloat = 10
                let minLX = plotRect.minX - 6
                let maxLX = plotRect.maxX - 44
                let clampedCenterX = min(max(p.x - lw / 2, minLX), max(minLX, maxLX))
                let candidates: [CGRect] = [
                    CGRect(x: clampedCenterX, y: p.y - 14, width: lw, height: lh),
                    CGRect(x: clampedCenterX, y: p.y + 6, width: lw, height: lh),
                    CGRect(x: min(p.x + 6, max(minLX, maxLX)), y: p.y - 5, width: lw, height: lh),
                    CGRect(x: max(p.x - 54, minLX), y: p.y - 5, width: lw, height: lh),
                ]
                let chosen = candidates.first { cand in
                    !placedLabels.contains { $0.intersects(cand) }
                } ?? candidates[0]
                placedLabels.append(chosen)
                drawString(
                    label,
                    in: chosen,
                    font: .monospacedDigitSystemFont(ofSize: 6.4, weight: .semibold),
                    color: theme.inkSecondary,
                    alignment: .center
                )
            }
        }
    }

    // MARK: - Multi-Series Line Chart

    static func drawMultiLineChart(in cg: CGContext, rect: CGRect, chart: ReportMultiLineChart, theme: ReportTheme, locale: Locale = .current) {
        fillRounded(cg, rect: rect, radius: 8, fill: theme.white, stroke: theme.border, lineWidth: 0.8)
        let padX: CGFloat = 14
        let subW = chart.subtitle.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 8)]).width + 8 } ?? 0
        drawString(
            chart.title,
            in: CGRect(x: rect.minX + padX, y: rect.minY + 9, width: max(40, rect.width - padX * 2 - subW), height: 13),
            font: .systemFont(ofSize: 9.8, weight: .bold),
            color: theme.inkPrimary
        )
        if let subtitle = chart.subtitle, !subtitle.isEmpty {
            drawString(
                subtitle,
                in: CGRect(x: rect.maxX - padX - subW, y: rect.minY + 10, width: subW, height: 12),
                font: .systemFont(ofSize: 8, weight: .regular),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        // Wrapping legend row.
        var lx = rect.minX + padX
        var ly = rect.minY + 25
        let legendFont = UIFont.systemFont(ofSize: 6.9, weight: .semibold)
        var legendRows = 1
        for series in chart.series {
            let size = (series.name as NSString).size(withAttributes: [.font: legendFont])
            let itemW = size.width + 18
            if lx + itemW > rect.maxX - padX && lx > rect.minX + padX {
                if legendRows >= 2 { break }
                lx = rect.minX + padX
                ly += 11
                legendRows += 1
            }
            let color = theme.seriesColor(at: series.colorIndex)
            cg.setFillColor(color.cgColor)
            cg.fillEllipse(in: CGRect(x: lx, y: ly + 1.5, width: 6, height: 6))
            drawString(series.name, in: CGRect(x: lx + 9, y: ly, width: size.width + 2, height: 10), font: legendFont, color: theme.inkSecondary)
            lx += itemW + 4
        }

        let plotTopOffset: CGFloat = 38 + CGFloat(legendRows - 1) * 11 + 10
        let plotRect = CGRect(
            x: rect.minX + 48,
            y: rect.minY + plotTopOffset,
            width: rect.width - 64,
            height: rect.height - plotTopOffset - 30
        )
        guard plotRect.width > 30, plotRect.height > 30 else { return }

        var allX: [Double] = []
        var allY: [Double] = []
        for s in chart.series {
            for p in s.points { allX.append(p.x); allY.append(p.y) }
        }
        if let ref = chart.referenceValue { allY.append(ref) }
        guard let rawMinX = allX.min(), let rawMaxX = allX.max(),
              let rawMinY = allY.min(), let rawMaxY = allY.max() else { return }

        let spanX = max(rawMaxX - rawMinX, 1e-3)
        let spanY = max(rawMaxY - rawMinY, 1e-3)
        let minX = rawMinX - spanX * 0.03
        let maxX = rawMaxX + spanX * 0.03
        let minY = rawMinY - spanY * 0.08
        let maxY = rawMaxY + spanY * 0.14

        func mapPoint(_ x: Double, _ y: Double) -> CGPoint {
            let fx = (x - minX) / max(maxX - minX, 1e-6)
            let fy = (y - minY) / max(maxY - minY, 1e-6)
            return CGPoint(
                x: plotRect.minX + CGFloat(fx) * plotRect.width,
                y: plotRect.maxY - CGFloat(fy) * plotRect.height
            )
        }

        // Grid + Y ticks.
        for step in 0...3 {
            let f = CGFloat(step) / 3.0
            let y = plotRect.maxY - f * plotRect.height
            cg.saveGState()
            cg.setStrokeColor((step == 0 ? theme.border : theme.gridLine).cgColor)
            cg.setLineWidth(step == 0 ? 0.9 : 0.6)
            if step > 0 { cg.setLineDash(phase: 0, lengths: [3, 3]) }
            cg.move(to: CGPoint(x: plotRect.minX, y: y))
            cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            cg.strokePath()
            cg.restoreGState()

            let valY = minY + (maxY - minY) * Double(f)
            drawString(
                formatAxisValue(valY, span: maxY - minY, locale: locale),
                in: CGRect(x: rect.minX + 4, y: y - 5, width: 40, height: 10),
                font: .monospacedDigitSystemFont(ofSize: 6.8, weight: .regular),
                color: theme.inkMuted,
                alignment: .right
            )
        }

        // X tick labels.
        if let xLabels = chart.xTickLabels, !xLabels.isEmpty {
            let maxXTicks = max(2, min(6, Int(plotRect.width / 54)))
            let idxs = sampleTickIndices(count: xLabels.count, maxTicks: maxXTicks)
            for idx in idxs {
                let frac = xLabels.count == 1 ? 0.5 : CGFloat(idx) / CGFloat(xLabels.count - 1)
                let x = plotRect.minX + frac * plotRect.width
                let clampedX = min(max(x - 24, plotRect.minX - 6), plotRect.maxX - 42)
                drawString(
                    xLabels[idx],
                    in: CGRect(x: clampedX, y: plotRect.maxY + 3, width: 48, height: 10),
                    font: .monospacedDigitSystemFont(ofSize: 6.6, weight: .regular),
                    color: theme.inkMuted,
                    alignment: .center
                )
            }
        }

        drawString(
            chart.xAxisLabel,
            in: CGRect(x: plotRect.minX, y: rect.maxY - 14, width: plotRect.width, height: 11),
            font: .systemFont(ofSize: 7.1, weight: .semibold),
            color: theme.inkSecondary,
            alignment: .center
        )
        drawString(
            chart.yAxisLabel,
            in: CGRect(x: rect.minX + padX, y: plotRect.minY - 11, width: 100, height: 9),
            font: .systemFont(ofSize: 6.7, weight: .semibold),
            color: theme.inkMuted
        )

        // Reference line.
        if let ref = chart.referenceValue {
            let refY = mapPoint(minX, ref).y
            cg.saveGState()
            cg.setStrokeColor(theme.inkMuted.cgColor)
            cg.setLineWidth(1.0)
            cg.setLineDash(phase: 0, lengths: [4, 3])
            cg.move(to: CGPoint(x: plotRect.minX, y: refY))
            cg.addLine(to: CGPoint(x: plotRect.maxX, y: refY))
            cg.strokePath()
            cg.restoreGState()
            if let label = chart.referenceLabel, !label.isEmpty {
                let font = UIFont.monospacedDigitSystemFont(ofSize: 6.2, weight: .bold)
                let size = (label as NSString).size(withAttributes: [.font: font])
                let pill = CGRect(x: plotRect.maxX - size.width - 10, y: max(plotRect.minY, refY - 12), width: size.width + 8, height: 10.5)
                fillRounded(cg, rect: pill, radius: 5, fill: theme.inkSecondary)
                drawString(label, in: pill.insetBy(dx: 4, dy: 1.5), font: font, color: theme.white, alignment: .center)
            }
        }

        // Series lines & dots.
        cg.saveGState()
        cg.clip(to: plotRect.insetBy(dx: -4, dy: -4))
        for series in chart.series where !series.points.isEmpty {
            let color = theme.seriesColor(at: series.colorIndex)
            let mapped = series.points.map { mapPoint($0.x, $0.y) }
            if mapped.count >= 2 {
                cg.saveGState()
                cg.setStrokeColor(color.cgColor)
                cg.setLineWidth(1.9)
                cg.setLineJoin(.round)
                cg.setLineCap(.round)
                if series.dashed { cg.setLineDash(phase: 0, lengths: [4, 3]) }
                cg.move(to: mapped[0])
                for p in mapped.dropFirst() { cg.addLine(to: p) }
                cg.strokePath()
                cg.restoreGState()
            }
            for p in mapped {
                let r: CGFloat = 3.0
                let dot = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                cg.setFillColor(color.cgColor)
                cg.fillEllipse(in: dot)
                cg.setStrokeColor(theme.white.cgColor)
                cg.setLineWidth(1.1)
                cg.strokeEllipse(in: dot)
            }
        }
        cg.restoreGState()
    }

    // MARK: - Bilateral Mobility Bar

    static func drawBilateralItem(in cg: CGContext, rect: CGRect, item: ReportBilateralItem, theme: ReportTheme) {
        fillRounded(cg, rect: rect, radius: 6, fill: theme.surfaceCard, stroke: theme.border, lineWidth: 0.6)
        let padX: CGFloat = 10
        let toneColor = theme.color(for: item.tone)

        drawString(
            item.label,
            in: CGRect(x: rect.minX + padX, y: rect.minY + 5, width: rect.width * 0.65, height: 12),
            font: .systemFont(ofSize: 8.6, weight: .semibold),
            color: theme.inkPrimary
        )

        if let asym = item.asymmetryText, !asym.isEmpty {
            let aFont = UIFont.monospacedDigitSystemFont(ofSize: 7.2, weight: .bold)
            let aSize = (asym as NSString).size(withAttributes: [.font: aFont])
            let pill = CGRect(x: rect.maxX - padX - aSize.width - 10, y: rect.minY + 4, width: aSize.width + 10, height: 13)
            fillRounded(cg, rect: pill, radius: 6.5, fill: theme.softBackground(for: item.tone))
            drawString(asym, in: pill.insetBy(dx: 5, dy: 2), font: aFont, color: toneColor, alignment: .center)
        }

        let valueW: CGFloat = 46
        let barAreaX = rect.minX + padX + valueW + 4
        let barAreaW = rect.width - padX * 2 - valueW * 2 - 8
        let midX = barAreaX + barAreaW / 2
        let halfW = max(10, barAreaW / 2 - 4)
        let barY = rect.maxY - 12
        let barH: CGFloat = 6
        let maxVal = max(item.leftValue, item.rightValue, 1e-3)

        fillRounded(cg, rect: CGRect(x: barAreaX, y: barY, width: halfW, height: barH), radius: 3, fill: theme.gridLine)
        fillRounded(cg, rect: CGRect(x: midX + 4, y: barY, width: halfW, height: barH), radius: 3, fill: theme.gridLine)

        if item.leftValue > 0 {
            let leftFillW = max(2, halfW * CGFloat(item.leftValue / maxVal))
            fillRounded(cg, rect: CGRect(x: midX - 4 - leftFillW, y: barY, width: leftFillW, height: barH), radius: 3, fill: theme.accent)
        }
        if item.rightValue > 0 {
            let rightFillW = max(2, halfW * CGFloat(item.rightValue / maxVal))
            fillRounded(cg, rect: CGRect(x: midX + 4, y: barY, width: rightFillW, height: barH), radius: 3, fill: toneColor == theme.inkSecondary ? theme.accentBright : toneColor)
        }

        cg.setFillColor(theme.inkMuted.withAlphaComponent(0.6).cgColor)
        cg.fill(CGRect(x: midX - 0.5, y: barY - 2, width: 1, height: barH + 4))

        drawString(item.leftText, in: CGRect(x: rect.minX + padX, y: barY - 2, width: valueW, height: 11), font: .monospacedDigitSystemFont(ofSize: 8.2, weight: .semibold), color: theme.inkPrimary, alignment: .left)
        drawString(item.rightText, in: CGRect(x: rect.maxX - padX - valueW, y: barY - 2, width: valueW, height: 11), font: .monospacedDigitSystemFont(ofSize: 8.2, weight: .semibold), color: theme.inkPrimary, alignment: .right)
    }

    // MARK: - Image Grid Row

    static func drawImageRow(
        in cg: CGContext,
        rect: CGRect,
        items: [ReportImageItem],
        columns: Int,
        images: [String: UIImage],
        theme: ReportTheme
    ) {
        let cols = max(1, columns)
        let gap: CGFloat = 10
        let cellW = (rect.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let captionH: CGFloat = 26
        let imgH = max(30, rect.height - captionH)

        for (index, item) in items.enumerated() {
            let cardRect = CGRect(
                x: rect.minX + CGFloat(index) * (cellW + gap),
                y: rect.minY,
                width: cellW,
                height: rect.height
            )
            fillRounded(cg, rect: cardRect, radius: 7, fill: theme.white, stroke: theme.border, lineWidth: 0.75)

            let imageRect = CGRect(x: cardRect.minX, y: cardRect.minY, width: cardRect.width, height: imgH)
            cg.saveGState()
            let topCorners = UIBezierPath(
                roundedRect: imageRect,
                byRoundingCorners: [.topLeft, .topRight],
                cornerRadii: CGSize(width: 7, height: 7)
            )
            cg.addPath(topCorners.cgPath)
            cg.clip()
            cg.setFillColor(theme.mediaFrameBackground.cgColor)
            cg.fill(imageRect)
            if let image = images[item.imageID], image.size.width > 0, image.size.height > 0 {
                let scale = min(imageRect.width / image.size.width, imageRect.height / image.size.height)
                let drawW = image.size.width * scale
                let drawH = image.size.height * scale
                image.draw(in: CGRect(x: imageRect.midX - drawW / 2, y: imageRect.midY - drawH / 2, width: drawW, height: drawH))
            }
            cg.restoreGState()

            drawString(item.caption, in: CGRect(x: cardRect.minX + 7, y: imageRect.maxY + 4, width: cardRect.width - 14, height: 11), font: .systemFont(ofSize: 8.0, weight: .semibold), color: theme.inkPrimary)
            if let sub = item.subtitle, !sub.isEmpty {
                drawString(sub, in: CGRect(x: cardRect.minX + 7, y: imageRect.maxY + 14, width: cardRect.width - 14, height: 10), font: .monospacedDigitSystemFont(ofSize: 7.0, weight: .regular), color: theme.inkMuted)
            }
        }
    }

    // MARK: - Podium (Top 3)

    static func drawPodium(in cg: CGContext, rect: CGRect, items: [ReportPodiumItem], theme: ReportTheme) {
        let count = min(3, items.count)
        guard count > 0 else { return }
        let gap: CGFloat = 10
        let cardW = (rect.width - gap * CGFloat(count - 1)) / CGFloat(count)
        for (idx, item) in items.prefix(3).enumerated() {
            let cardRect = CGRect(x: rect.minX + CGFloat(idx) * (cardW + gap), y: rect.minY, width: cardW, height: rect.height)
            let stripeColor: UIColor
            switch item.rank {
            case 1: stripeColor = theme.positive
            case 2: stripeColor = theme.accent
            default: stripeColor = theme.inkSecondary
            }
            let bg = item.rank == 1 ? theme.softBackground(for: .positive) : theme.surfaceCard
            let stroke = item.rank == 1 ? theme.positive.withAlphaComponent(0.35) : theme.border
            fillRounded(cg, rect: cardRect, radius: 8, fill: bg, stroke: stroke, lineWidth: 0.8)

            cg.saveGState()
            cg.addPath(UIBezierPath(roundedRect: cardRect, cornerRadius: 8).cgPath)
            cg.clip()
            cg.setFillColor(stripeColor.cgColor)
            cg.fill(CGRect(x: cardRect.minX, y: cardRect.minY, width: cardRect.width, height: 3))
            cg.restoreGState()

            let inner = cardRect.insetBy(dx: 10, dy: 8)
            let rankPill = CGRect(x: inner.minX, y: inner.minY, width: 24, height: 14)
            fillRounded(cg, rect: rankPill, radius: 7, fill: stripeColor)
            drawString("#\(item.rank)", in: rankPill.insetBy(dx: 2, dy: 2), font: .monospacedDigitSystemFont(ofSize: 7.5, weight: .bold), color: theme.white, alignment: .center)

            drawString(item.name, in: CGRect(x: inner.minX, y: inner.minY + 19, width: inner.width, height: 14), font: .systemFont(ofSize: 9.5, weight: .bold), color: theme.inkPrimary)
            let valFont = fitFont(item.valueText, maxWidth: inner.width, startSize: 15, minSize: 11, weight: .bold)
            drawString(item.valueText, in: CGRect(x: inner.minX, y: inner.minY + 35, width: inner.width, height: 18), font: valFont, color: item.rank == 1 ? theme.positive : theme.inkPrimary)
            if let detail = item.detail, !detail.isEmpty {
                drawString(detail, in: CGRect(x: inner.minX, y: inner.maxY - 11, width: inner.width, height: 11), font: .monospacedDigitSystemFont(ofSize: 7.2, weight: .regular), color: theme.inkSecondary)
            }
        }
    }

    // MARK: - Coach Notes & Signature Block

    static func drawSignature(in cg: CGContext, rect: CGRect, signature: ReportSignatureBlock, theme: ReportTheme) {
        var cursorY = rect.minY
        if let notes = signature.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let hasFooter = (signature.signedBy?.isEmpty == false)
                || (signature.organization?.isEmpty == false)
                || (signature.dateText?.isEmpty == false)
            let cardH = hasFooter ? max(28, rect.height - 32) : rect.height
            let cardRect = CGRect(x: rect.minX, y: cursorY, width: rect.width, height: cardH)
            fillRounded(cg, rect: cardRect, radius: 7, fill: theme.surfaceCard, stroke: theme.border, lineWidth: 0.7)
            cg.saveGState()
            cg.addPath(UIBezierPath(roundedRect: cardRect, cornerRadius: 7).cgPath)
            cg.clip()
            cg.setFillColor(theme.accent.cgColor)
            cg.fill(CGRect(x: cardRect.minX, y: cardRect.minY, width: 3.5, height: cardRect.height))
            cg.restoreGState()

            var innerY = cardRect.minY + 8
            if let title = signature.notesTitle, !title.isEmpty {
                drawString(title, in: CGRect(x: cardRect.minX + 12, y: innerY, width: cardRect.width - 20, height: 12), font: .systemFont(ofSize: 8.3, weight: .bold), color: theme.accent)
                innerY += 14
            }
            drawString(
                notes.trimmingCharacters(in: .whitespacesAndNewlines),
                in: CGRect(x: cardRect.minX + 12, y: innerY, width: cardRect.width - 20, height: max(10, cardRect.maxY - innerY - 6)),
                font: .systemFont(ofSize: 8.5, weight: .regular),
                color: theme.inkPrimary,
                lineBreak: .byWordWrapping
            )
            cursorY = cardRect.maxY + 8
        }

        let leftParts = [signature.signedBy, signature.organization]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let dateText = signature.dateText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !leftParts.isEmpty || !dateText.isEmpty {
            cg.setStrokeColor(theme.border.cgColor)
            cg.setLineWidth(0.7)
            cg.move(to: CGPoint(x: rect.minX, y: cursorY + 4))
            cg.addLine(to: CGPoint(x: rect.maxX, y: cursorY + 4))
            cg.strokePath()
            if !leftParts.isEmpty {
                drawString(
                    leftParts.joined(separator: "  ·  "),
                    in: CGRect(x: rect.minX, y: cursorY + 9, width: rect.width * 0.65, height: 12),
                    font: .systemFont(ofSize: 8.0, weight: .semibold),
                    color: theme.inkPrimary
                )
            }
            if !dateText.isEmpty {
                drawString(
                    dateText,
                    in: CGRect(x: rect.maxX - rect.width * 0.35, y: cursorY + 9, width: rect.width * 0.35, height: 12),
                    font: .monospacedDigitSystemFont(ofSize: 7.8, weight: .regular),
                    color: theme.inkMuted,
                    alignment: .right
                )
            }
        }
    }

    // MARK: - Divider

    static func drawDivider(in cg: CGContext, rect: CGRect, theme: ReportTheme) {
        cg.setStrokeColor(theme.border.cgColor)
        cg.setLineWidth(0.6)
        cg.move(to: CGPoint(x: rect.minX, y: rect.midY))
        cg.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        cg.strokePath()
    }

    // MARK: - Callout

    static func drawCallout(in cg: CGContext, rect: CGRect, callout: ReportCallout, theme: ReportTheme) {
        let toneColor = theme.color(for: callout.tone)
        let radius: CGFloat = callout.compact ? 4.5 : 6
        fillRounded(cg, rect: rect, radius: radius, fill: theme.softBackground(for: callout.tone), stroke: toneColor.withAlphaComponent(0.22), lineWidth: 0.6)
        cg.saveGState()
        cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath)
        cg.clip()
        cg.setFillColor(toneColor.cgColor)
        cg.fill(CGRect(x: rect.minX, y: rect.minY, width: callout.compact ? 2.5 : 3.5, height: rect.height))
        cg.restoreGState()

        var y = rect.minY + (callout.compact ? 5 : 8)
        let textX = rect.minX + (callout.compact ? 9 : 12)
        let textW = rect.width - (callout.compact ? 14 : 20)
        if let title = callout.title, !title.isEmpty {
            drawString(
                title,
                in: CGRect(x: textX, y: y, width: textW, height: callout.compact ? 11 : 13),
                font: .systemFont(ofSize: callout.compact ? 7.6 : 8.4, weight: .bold),
                color: callout.tone == .neutral ? theme.inkPrimary : toneColor
            )
            y += callout.compact ? 12 : 14
        }
        drawString(
            callout.text,
            in: CGRect(x: textX, y: y, width: textW, height: max(9, rect.maxY - y - (callout.compact ? 4 : 6))),
            font: .systemFont(ofSize: callout.compact ? 7.5 : 8.4, weight: .regular),
            color: theme.inkSecondary,
            lineBreak: .byWordWrapping
        )
    }

    // MARK: - Table / Key-Value Backgrounds

    static func drawTableRowBackground(
        in cg: CGContext,
        rect: CGRect,
        isHeader: Bool,
        isAlternate: Bool,
        theme: ReportTheme
    ) {
        if isHeader {
            fillRounded(cg, rect: rect, radius: 3, fill: theme.accent.withAlphaComponent(0.11))
            cg.setFillColor(theme.accent.cgColor)
            cg.fill(CGRect(x: rect.minX, y: rect.maxY - 1.2, width: rect.width, height: 1.2))
        } else {
            if isAlternate {
                cg.setFillColor(theme.surfaceAltRow.cgColor)
                cg.fill(rect)
            }
            cg.setFillColor(theme.gridLine.cgColor)
            cg.fill(CGRect(x: rect.minX, y: rect.maxY, width: rect.width, height: 0.5))
        }
    }

    static func drawKeyValueCardBackground(in cg: CGContext, rect: CGRect, theme: ReportTheme) {
        fillRounded(
            cg,
            rect: rect,
            radius: 6,
            fill: theme.surfaceCard,
            stroke: theme.border,
            lineWidth: 0.6
        )
    }

    // MARK: - Running Header & Footer

    static func drawRunningHeader(
        in cg: CGContext,
        layout: ReportLayout,
        title: String,
        branding: ReportBranding = .empty,
        theme: ReportTheme
    ) {
        let y = layout.margins.top - 22
        cg.setFillColor(theme.accent.cgColor)
        cg.fill(CGRect(x: layout.margins.left, y: y + 1, width: 18, height: 3))
        drawString(
            title,
            in: CGRect(x: layout.margins.left + 24, y: y - 3, width: layout.contentRect.width - 130, height: 12),
            font: .systemFont(ofSize: 8.0, weight: .semibold),
            color: theme.inkMuted
        )
        let orgClean = branding.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        drawString(
            orgClean.isEmpty ? "OpenJump" : orgClean,
            in: CGRect(x: layout.pageSize.width - layout.margins.right - 110, y: y - 3, width: 110, height: 12),
            font: .systemFont(ofSize: 8.0, weight: .bold),
            color: theme.accent,
            alignment: .right
        )
    }

    static func drawFooter(
        in cg: CGContext,
        layout: ReportLayout,
        documentSubtitle: String? = nil,
        generatedAt: Date = Date(),
        branding: ReportBranding = .empty,
        pageNumber: Int,
        totalPages: Int,
        theme: ReportTheme,
        locale: Locale = .current
    ) {
        let footerY = layout.pageSize.height - layout.margins.bottom + 14
        cg.setStrokeColor(theme.border.cgColor)
        cg.setLineWidth(0.6)
        cg.move(to: CGPoint(x: layout.margins.left, y: footerY - 6))
        cg.addLine(to: CGPoint(x: layout.pageSize.width - layout.margins.right, y: footerY - 6))
        cg.strokePath()

        let orgClean = branding.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateStr = generatedAt.formatted(.dateTime.year().month(.abbreviated).day().locale(locale))
        let leftText = orgClean.isEmpty ? "OpenJump · \(dateStr)" : "\(orgClean) · OpenJump · \(dateStr)"
        drawString(
            leftText,
            in: CGRect(x: layout.margins.left, y: footerY, width: 212, height: 12),
            font: .systemFont(ofSize: 7.4, weight: .semibold),
            color: theme.inkMuted
        )

        if let sub = documentSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
            drawString(
                sub,
                in: CGRect(x: layout.margins.left + 218, y: footerY, width: max(40, layout.contentRect.width - 272), height: 12),
                font: .systemFont(ofSize: 7.4, weight: .regular),
                color: theme.inkMuted,
                alignment: .center
            )
        }

        let pill = CGRect(x: layout.pageSize.width - layout.margins.right - 46, y: footerY - 1.5, width: 46, height: 14)
        fillRounded(cg, rect: pill, radius: 7, fill: theme.surfaceCard, stroke: theme.border, lineWidth: 0.5)
        drawString(
            "\(pageNumber) / \(totalPages)",
            in: pill.insetBy(dx: 4, dy: 2),
            font: .monospacedDigitSystemFont(ofSize: 7.2, weight: .bold),
            color: theme.inkSecondary,
            alignment: .center
        )
    }
}
#endif
