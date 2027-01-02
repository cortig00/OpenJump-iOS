#if os(iOS)
import SwiftUI
import UIKit
import OpenJumpCore

/// Draws the Android brand mark (`ic_openjump_logo.png`) for share cards.
func drawOpenJumpBrandLogo(in context: CGContext, x: CGFloat, y: CGFloat, side: CGFloat) {
    guard let logo = AppResources.image(named: "ic_openjump_logo") else { return }
    context.saveGState()
    let rect = CGRect(x: x, y: y, width: side, height: side)
    UIBezierPath(roundedRect: rect, cornerRadius: side * 0.24).addClip()
    logo.draw(in: rect)
    context.restoreGState()
}

/// Draws a unified centered `[logo] OpenJump` lockup.
func drawCenteredBrandLockup(
    in context: CGContext,
    width: CGFloat,
    centerY: CGFloat,
    logoSide: CGFloat,
    fontSize: CGFloat,
    color: UIColor,
    wordmark: String = "OpenJump"
) {
    let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
    let attr = NSAttributedString(string: wordmark, attributes: [.font: font, .foregroundColor: color])
    let textSize = attr.size()
    let gap = logoSide * 0.28
    let totalW = logoSide + gap + textSize.width
    let startX = (width - totalW) / 2
    drawOpenJumpBrandLogo(in: context, x: startX, y: centerY - logoSide / 2, side: logoSide)
    attr.draw(at: CGPoint(x: startX + logoSide + gap, y: centerY - textSize.height / 2))
}

/// Share-card formats (fixed pixel sizes, deterministic output).
enum ShareCardFormat: String, CaseIterable, Identifiable {
    case post4x5
    case story9x16
    case square1x1

    var id: String { rawValue }

    var size: CGSize {
        switch self {
        case .post4x5: return CGSize(width: 1080, height: 1350)
        case .story9x16: return CGSize(width: 1080, height: 1920)
        case .square1x1: return CGSize(width: 1080, height: 1080)
        }
    }

    var label: String {
        switch self {
        case .post4x5: return "4:5"
        case .story9x16: return "9:16"
        case .square1x1: return "1:1"
        }
    }
}

enum ShareCardTheme: String, CaseIterable, Identifiable {
    case light
    case dark

    var id: String { rawValue }
}

/// Optional takeoff/landing frame photo shown on jump share cards. Images are
/// loaded on demand from the saved video and never persisted.
struct ShareCardKeyPhoto: Identifiable, Equatable {
    enum Role: String {
        case takeoff
        case landing

        var titleKey: String {
            switch self {
            case .takeoff: return "jumps.event.takeoff"
            case .landing: return "jumps.event.landing"
            }
        }
    }

    let role: Role
    let image: UIImage
    let ptsUs: Int64
    var crop: ShareCardPhotoCrop = .fit

    var id: String { role.rawValue }

    init(role: Role, image: UIImage, ptsUs: Int64, crop: ShareCardPhotoCrop = .fit) {
        self.role = role
        self.image = image
        self.ptsUs = ptsUs
        self.crop = crop
    }
}

/// Everything a share card needs, already resolved by the caller
/// (presentation only; nothing here is persisted).
struct ShareCardContent {
    let protocolKey: SavedProtocol
    let side: String?
    let athleteName: String?
    let date: Date
    let primaryMetric: SavedMetric
    let secondaryMetrics: [SavedMetric]
    let estimates: [SavedMetric]
    let bilateralGroup: BilateralDayGroup?
    let bilateralAggregation: BilateralAggregation
    let keyPhotos: [ShareCardKeyPhoto]

    func withKeyPhotos(_ photos: [ShareCardKeyPhoto]) -> ShareCardContent {
        ShareCardContent(
            protocolKey: protocolKey,
            side: side,
            athleteName: athleteName,
            date: date,
            primaryMetric: primaryMetric,
            secondaryMetrics: secondaryMetrics,
            estimates: estimates,
            bilateralGroup: bilateralGroup,
            bilateralAggregation: bilateralAggregation,
            keyPhotos: photos
        )
    }

    static func make(
        metrics: [SavedMetric],
        protocolKey: SavedProtocol,
        side: String? = nil,
        athleteName: String? = nil,
        date: Date,
        estimates: [SavedMetric] = [],
        bilateralGroup: BilateralDayGroup? = nil,
        bilateralAggregation: BilateralAggregation = .best,
        keyPhotos: [ShareCardKeyPhoto] = []
    ) -> ShareCardContent? {
        guard let primary = ProtocolPresentation.primaryMetric(in: metrics, protocolKey: protocolKey) else {
            return nil
        }
        return ShareCardContent(
            protocolKey: protocolKey,
            side: side,
            athleteName: athleteName,
            date: date,
            primaryMetric: primary,
            secondaryMetrics: metrics.filter { $0.ordinal != primary.ordinal },
            estimates: estimates,
            bilateralGroup: bilateralGroup,
            bilateralAggregation: bilateralAggregation,
            keyPhotos: keyPhotos
        )
    }
}

/// Deterministic PNG renderer built on `UIGraphicsImageRenderer` /
/// CoreGraphics text drawing (deliberately no `SwiftUI.ImageRenderer`
/// for predictable output on iOS 16).
enum ShareCardRenderer {
    static func render(
        content: ShareCardContent,
        format: ShareCardFormat,
        theme: ShareCardTheme,
        colorblindMode: Bool,
        includeEstimates: Bool,
        units: UnitProfile,
        locale: Locale,
        language: AppLanguage
    ) -> UIImage {
        let size = format.size
        let formatRenderer = UIGraphicsImageRendererFormat()
        formatRenderer.scale = 1
        formatRenderer.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: formatRenderer)
        let colors = palette(theme: theme, colorblindMode: colorblindMode)

        return renderer.image { context in
            let cgContext = context.cgContext
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [colors.background.cgColor, colors.backgroundBottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: 0, y: size.height),
                    options: []
                )
            } else {
                cgContext.setFillColor(colors.background.cgColor)
                cgContext.fill(CGRect(origin: .zero, size: size))
            }

            let width = size.width
            let height = size.height
            let margin = width * 0.085

            // Crisp top accent bar + centered brand lockup.
            cgContext.setFillColor(colors.accent.cgColor)
            cgContext.fill(CGRect(x: 0, y: 0, width: width, height: height * 0.012))
            drawCenteredBrandLockup(
                in: cgContext,
                width: width,
                centerY: height * 0.078,
                logoSide: width * 0.068,
                fontSize: width * 0.052,
                color: colors.accent
            )
            let headerFont = fittedCenteredFont(
                headerTitle(content, language: language),
                maxWidth: width - 2 * margin,
                base: width * 0.052,
                min: width * 0.032,
                weight: .bold
            )
            drawCentered(
                headerTitle(content, language: language),
                font: headerFont,
                color: colors.primaryText,
                width: width,
                centerY: height * 0.155,
                maxWidth: width - 2 * margin,
                in: cgContext
            )
            if let athleteName = content.athleteName, !athleteName.isEmpty {
                let athFont = fittedCenteredFont(
                    athleteName,
                    maxWidth: width - 2 * margin,
                    base: width * 0.04,
                    min: width * 0.026,
                    weight: .medium
                )
                drawCentered(
                    athleteName,
                    font: athFont,
                    color: colors.secondaryText,
                    width: width,
                    centerY: height * 0.212,
                    maxWidth: width - 2 * margin,
                    in: cgContext
                )
            }
            drawCentered(
                content.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)),
                font: .systemFont(ofSize: width * 0.031, weight: .regular),
                color: colors.secondaryText.withAlphaComponent(0.85),
                width: width,
                centerY: height * 0.258,
                maxWidth: width - 2 * margin,
                in: cgContext
            )

            let hasPhotos = !content.keyPhotos.isEmpty && content.bilateralGroup == nil
            if hasPhotos {
                drawKeyPhotos(
                    content.keyPhotos,
                    colors: colors,
                    width: width,
                    height: height,
                    margin: margin,
                    language: language,
                    in: cgContext
                )
            }

            if let group = content.bilateralGroup,
               let summary = content.bilateralAggregation == .best ? group.best : group.mean {
                drawBilateral(
                    group: group,
                    summary: summary,
                    colors: colors,
                    width: width,
                    height: height,
                    margin: margin,
                    units: units,
                    locale: locale,
                    language: language,
                    in: cgContext
                )
            } else {
                drawHero(
                    metric: content.primaryMetric,
                    colors: colors,
                    width: width,
                    height: height,
                    margin: margin,
                    units: units,
                    locale: locale,
                    language: language,
                    verticalOffsetFraction: hasPhotos ? CGFloat(ShareCardPhotoLayout.heroOffsetFraction) : 0,
                    in: cgContext
                )
            }

            // Secondary metrics (+ optional estimates) rendered inside sleek
            // rounded tonal row cards with left label + right bold value.
            let secondaryRows = content.secondaryMetrics.map {
                (name: metricName($0.key, language: language),
                 value: formattedMetric($0, units: units, locale: locale))
            }
            let estimateRows = content.estimates.map {
                (name: metricName($0.key, language: language),
                 value: formattedMetric($0, units: units, locale: locale))
            }
            var rows: [(name: String, value: String)] = []
            var secondaryIndex = 0
            var estimateIndex = 0
            for kind in ShareCardPhotoLayout.orderedRowKinds(
                secondaryCount: secondaryRows.count,
                estimateCount: estimateRows.count,
                includeEstimates: includeEstimates
            ) {
                switch kind {
                case .estimate:
                    if estimateIndex < estimateRows.count {
                        rows.append(estimateRows[estimateIndex])
                        estimateIndex += 1
                    }
                case .secondary:
                    if secondaryIndex < secondaryRows.count {
                        rows.append(secondaryRows[secondaryIndex])
                        secondaryIndex += 1
                    }
                }
            }
            let rowHeight = height * (hasPhotos ? 0.036 : 0.042)
            let rowInnerPad = width * 0.036
            for index in ShareCardPhotoLayout.visibleRowIndices(
                hasPhotos: hasPhotos, totalRows: rows.count
            ) {
                let row = rows[index]
                let rowY = CGFloat(ShareCardPhotoLayout.rowCenterY(
                    index: index, height: Double(height), hasPhotos: hasPhotos
                ))
                let pillRect = CGRect(
                    x: margin,
                    y: rowY - rowHeight / 2,
                    width: width - margin * 2,
                    height: rowHeight
                )
                let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: rowHeight * 0.32)
                cgContext.setFillColor(colors.cardSurface.cgColor)
                cgContext.addPath(pillPath.cgPath)
                cgContext.fillPath()
                cgContext.setStrokeColor(colors.cardBorder.cgColor)
                cgContext.setLineWidth(1)
                cgContext.addPath(pillPath.cgPath)
                cgContext.strokePath()

                let innerW = pillRect.width - rowInnerPad * 2
                let valFont = fittedCenteredFont(
                    row.value, maxWidth: innerW * 0.45,
                    base: width * 0.034, min: width * 0.022, weight: .bold
                )
                let valAttr = NSAttributedString(string: row.value, attributes: [
                    .font: valFont, .foregroundColor: colors.primaryText,
                ])
                let valSize = valAttr.size()
                valAttr.draw(at: CGPoint(
                    x: pillRect.maxX - rowInnerPad - valSize.width,
                    y: pillRect.midY - valSize.height / 2
                ))

                let labelMaxW = max(innerW - valSize.width - width * 0.03, innerW * 0.45)
                let labelFont = fittedCenteredFont(
                    row.name, maxWidth: labelMaxW,
                    base: width * 0.031, min: width * 0.02, weight: .medium
                )
                let para = NSMutableParagraphStyle()
                para.lineBreakMode = .byTruncatingTail
                let labelAttr = NSAttributedString(string: row.name, attributes: [
                    .font: labelFont, .foregroundColor: colors.secondaryText, .paragraphStyle: para,
                ])
                let labelSize = labelAttr.size()
                labelAttr.draw(in: CGRect(
                    x: pillRect.minX + rowInnerPad,
                    y: pillRect.midY - labelSize.height / 2,
                    width: labelMaxW,
                    height: labelSize.height
                ))
            }

            // Hairline footer divider + centered compact brand lockup.
            cgContext.setStrokeColor(colors.cardBorder.cgColor)
            cgContext.setLineWidth(1)
            cgContext.move(to: CGPoint(x: margin, y: height * 0.91))
            cgContext.addLine(to: CGPoint(x: width - margin, y: height * 0.91))
            cgContext.strokePath()
            drawCenteredBrandLockup(
                in: cgContext,
                width: width,
                centerY: height * 0.948,
                logoSide: width * 0.042,
                fontSize: width * 0.031,
                color: colors.secondaryText
            )
        }
    }

    // MARK: - Sections

    private static func headerTitle(_ content: ShareCardContent, language: AppLanguage) -> String {
        var title = AppText.string(content.protocolKey.titleKey, language: language)
        if let side = content.side {
            title += " · " + AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
        }
        return title
    }

    /// Two rounded key-photo thumbnails (takeoff, landing) between the date
    /// and hero metric on jump share cards. When present, the hero and
    /// secondary rows shift down and the list is limited to three rows so
    /// nothing overlaps the footer.
    private static func drawKeyPhotos(
        _ photos: [ShareCardKeyPhoto],
        colors: Palette,
        width: CGFloat,
        height: CGFloat,
        margin: CGFloat,
        language: AppLanguage,
        in context: CGContext
    ) {
        let shown = Array(photos.prefix(ShareCardPhotoLayout.maxPhotos))
        guard !shown.isEmpty else { return }
        let rects = ShareCardPhotoLayout.photoRects(
            count: shown.count,
            width: Double(width),
            height: Double(height),
            margin: Double(margin),
            gap: Double(width * 0.03)
        )
        for (index, photo) in shown.enumerated() {
            guard rects.indices.contains(index) else { break }
            let rect = CGRect(
                x: CGFloat(rects[index].x),
                y: CGFloat(rects[index].y),
                width: CGFloat(rects[index].width),
                height: CGFloat(rects[index].height)
            )
            let path = UIBezierPath(roundedRect: rect, cornerRadius: width * 0.025)
            context.saveGState()
            path.addClip()
            let image = photo.image
            if image.size.width > 0, image.size.height > 0 {
                let cellRect = ShareCardPhotoRect(
                    x: Double(rect.minX), y: Double(rect.minY),
                    width: Double(rect.width), height: Double(rect.height)
                )
                if photo.crop.mode == .fit {
                    // Darkened cover-fill backdrop avoids flat empty letterbox bars.
                    let coverScale = max(rect.width / image.size.width, rect.height / image.size.height)
                    let coverW = image.size.width * coverScale
                    let coverH = image.size.height * coverScale
                    image.draw(in: CGRect(
                        x: rect.midX - coverW / 2,
                        y: rect.midY - coverH / 2,
                        width: coverW,
                        height: coverH
                    ))
                    context.setFillColor(UIColor.black.withAlphaComponent(0.58).cgColor)
                    context.fill(rect)

                    // Crisp full aspect-fit frame centered on top (zero head/foot crop).
                    let fit = ShareCardPhotoLayout.aspectFitRect(
                        imageWidth: Double(image.size.width),
                        imageHeight: Double(image.size.height),
                        cell: cellRect
                    )
                    let fitRect = CGRect(
                        x: CGFloat(fit.x), y: CGFloat(fit.y),
                        width: CGFloat(fit.width), height: CGFloat(fit.height)
                    )
                    image.draw(in: fitRect)
                    context.setStrokeColor(UIColor.white.withAlphaComponent(0.28).cgColor)
                    context.setLineWidth(1.5)
                    context.stroke(fitRect)
                } else {
                    let drawn = ShareCardPhotoLayout.drawRect(
                        imageWidth: Double(image.size.width),
                        imageHeight: Double(image.size.height),
                        cell: cellRect,
                        crop: photo.crop
                    )
                    image.draw(in: CGRect(
                        x: CGFloat(drawn.x), y: CGFloat(drawn.y),
                        width: CGFloat(drawn.width), height: CGFloat(drawn.height)
                    ))
                }
            } else {
                context.setFillColor(colors.cardSurface.cgColor)
                context.fill(rect)
            }
            context.restoreGState()

            context.setStrokeColor(colors.accent.withAlphaComponent(0.55).cgColor)
            context.setLineWidth(max(width * 0.003, 1.5))
            context.addPath(path.cgPath)
            context.strokePath()

            // Compact top-left frosted tag pill with accent dot (keeps feet clear).
            let caption = AppText.string(photo.role.titleKey, language: language)
            let captionFont = UIFont.systemFont(ofSize: width * 0.025, weight: .bold)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: captionFont,
                .foregroundColor: UIColor.white,
            ]
            let textSize = (caption as NSString).size(withAttributes: attributes)
            let dotSide = width * 0.012
            let pillPadX = width * 0.016
            let pillPadY = height * 0.005
            let pillGap = width * 0.01
            let pillW = pillPadX * 2 + dotSide + pillGap + textSize.width
            let pillH = max(textSize.height, dotSide) + pillPadY * 2
            let pill = CGRect(
                x: rect.minX + width * 0.016,
                y: rect.minY + width * 0.016,
                width: min(pillW, rect.width - width * 0.032),
                height: pillH
            )
            context.saveGState()
            context.setFillColor(UIColor.black.withAlphaComponent(0.68).cgColor)
            context.addPath(UIBezierPath(roundedRect: pill, cornerRadius: pillH / 2).cgPath)
            context.fillPath()
            context.setFillColor(colors.accent.cgColor)
            context.fillEllipse(in: CGRect(
                x: pill.minX + pillPadX,
                y: pill.midY - dotSide / 2,
                width: dotSide,
                height: dotSide
            ))
            context.restoreGState()
            let captionStyle = NSMutableParagraphStyle()
            captionStyle.lineBreakMode = .byTruncatingTail
            var boundedAttrs = attributes
            boundedAttrs[.paragraphStyle] = captionStyle
            let textX = pill.minX + pillPadX + dotSide + pillGap
            let textW = max(pill.width - pillPadX * 2 - dotSide - pillGap, 1)
            NSAttributedString(string: caption, attributes: boundedAttrs).draw(
                in: CGRect(x: textX, y: pill.midY - textSize.height / 2, width: textW, height: textSize.height)
            )
        }
    }

    private static func drawHero(
        metric: SavedMetric,
        colors: Palette,
        width: CGFloat,
        height: CGFloat,
        margin: CGFloat,
        units: UnitProfile,
        locale: Locale,
        language: AppLanguage,
        verticalOffsetFraction: CGFloat = 0,
        in context: CGContext
    ) {
        let valueY = height * (0.42 + verticalOffsetFraction)
        let unitY = height * (0.525 + verticalOffsetFraction)
        let nameY = height * (0.58 + verticalOffsetFraction)
        let cardTop = valueY - height * 0.085
        let cardBottom = nameY + height * 0.036
        let cardRect = CGRect(x: margin, y: cardTop, width: width - margin * 2, height: max(cardBottom - cardTop, 60))
        let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: width * 0.032)
        context.saveGState()
        context.setFillColor(colors.cardSurface.cgColor)
        context.addPath(cardPath.cgPath)
        context.fillPath()
        context.setStrokeColor(colors.accent.withAlphaComponent(0.32).cgColor)
        context.setLineWidth(max(width * 0.0025, 1.5))
        context.addPath(cardPath.cgPath)
        context.strokePath()
        context.restoreGState()

        let parts = formattedMetricParts(metric, units: units, locale: locale)
        let font = fittedCenteredFont(
            parts.valueString,
            maxWidth: cardRect.width * 0.86,
            base: width * 0.16,
            min: width * 0.05,
            weight: .bold
        )
        drawCentered(
            parts.valueString,
            font: font,
            color: colors.primaryText,
            width: width,
            centerY: valueY,
            maxWidth: cardRect.width * 0.9,
            in: context
        )
        drawCentered(
            parts.unitString,
            font: .systemFont(ofSize: width * 0.052, weight: .bold),
            color: colors.accent,
            width: width,
            centerY: unitY,
            maxWidth: cardRect.width * 0.9,
            in: context
        )
        drawCentered(
            metricName(metric.key, language: language).uppercased(),
            font: .systemFont(ofSize: width * 0.031, weight: .semibold),
            color: colors.secondaryText,
            width: width,
            centerY: nameY,
            maxWidth: cardRect.width * 0.9,
            in: context
        )
    }

    private static func drawBilateral(
        group: BilateralDayGroup,
        summary: BilateralSummary,
        colors: Palette,
        width: CGFloat,
        height: CGFloat,
        margin: CGFloat,
        units: UnitProfile,
        locale: Locale,
        language: AppLanguage,
        in context: CGContext
    ) {
        func formattedValue(_ value: Double) -> String {
            guard let metric = try? SavedMetric(
                key: group.metricKey, unit: group.unit, value: value, ordinal: 0
            ) else { return "\(value)" }
            return formattedMetric(metric, units: units, locale: locale)
        }
        let gap = width * 0.035
        let cardW = (width - margin * 2 - gap) / 2
        let cardTop = height * 0.315
        let cardH = height * 0.185
        let leftRect = CGRect(x: margin, y: cardTop, width: cardW, height: cardH)
        let rightRect = CGRect(x: margin + cardW + gap, y: cardTop, width: cardW, height: cardH)

        for (rect, labelKey, value, tint) in [
            (leftRect, "jumps.setup.left", formattedValue(summary.leftValue), colors.left),
            (rightRect, "jumps.setup.right", formattedValue(summary.rightValue), colors.right),
        ] {
            let path = UIBezierPath(roundedRect: rect, cornerRadius: width * 0.028)
            context.saveGState()
            context.setFillColor(colors.cardSurface.cgColor)
            context.addPath(path.cgPath)
            context.fillPath()
            path.addClip()
            context.setFillColor(tint.cgColor)
            context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height * 0.008))
            context.restoreGState()
            context.setStrokeColor(tint.withAlphaComponent(0.35).cgColor)
            context.setLineWidth(1.5)
            context.addPath(path.cgPath)
            context.strokePath()

            drawCenteredAt(
                AppText.string(labelKey, language: language).uppercased(),
                font: .systemFont(ofSize: width * 0.034, weight: .bold),
                color: tint,
                centerX: rect.midX,
                centerY: rect.minY + rect.height * 0.32,
                maxWidth: rect.width * 0.88,
                in: context
            )
            let vFont = fittedCenteredFont(value, maxWidth: rect.width * 0.86, base: width * 0.08, min: width * 0.036, weight: .bold)
            drawCenteredAt(
                value,
                font: vFont,
                color: colors.primaryText,
                centerX: rect.midX,
                centerY: rect.minY + rect.height * 0.66,
                maxWidth: rect.width * 0.88,
                in: context
            )
        }

        let asymRect = CGRect(x: margin, y: height * 0.525, width: width - margin * 2, height: height * 0.095)
        let asymPath = UIBezierPath(roundedRect: asymRect, cornerRadius: width * 0.026)
        context.setFillColor(colors.cardSurface.cgColor)
        context.addPath(asymPath.cgPath)
        context.fillPath()
        context.setStrokeColor(colors.accent.withAlphaComponent(0.3).cgColor)
        context.setLineWidth(1.2)
        context.addPath(asymPath.cgPath)
        context.strokePath()

        let asymmetry = summary.asymmetryPercent.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%"
        drawCentered(
            asymmetry,
            font: .systemFont(ofSize: width * 0.056, weight: .bold),
            color: colors.accent,
            width: width,
            centerY: asymRect.minY + asymRect.height * 0.38,
            maxWidth: asymRect.width * 0.88,
            in: context
        )
        drawCentered(
            AppText.string("bilateral.asymmetry", language: language).uppercased(),
            font: .systemFont(ofSize: width * 0.028, weight: .semibold),
            color: colors.secondaryText,
            width: width,
            centerY: asymRect.minY + asymRect.height * 0.74,
            maxWidth: asymRect.width * 0.88,
            in: context
        )
    }

    // MARK: - Text drawing

    @discardableResult
    private static func drawCentered(
        _ text: String,
        font: UIFont,
        color: UIColor,
        width: CGFloat,
        centerY: CGFloat,
        maxWidth: CGFloat,
        in context: CGContext
    ) -> CGFloat {
        drawCenteredAt(text, font: font, color: color, centerX: width / 2, centerY: centerY, maxWidth: maxWidth, in: context)
    }

    @discardableResult
    private static func drawCenteredAt(
        _ text: String,
        font: UIFont,
        color: UIColor,
        centerX: CGFloat,
        centerY: CGFloat,
        maxWidth: CGFloat,
        in context: CGContext
    ) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let bounds = attributed.boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let rect = CGRect(
            x: centerX - bounds.width / 2,
            y: centerY - bounds.height / 2,
            width: bounds.width,
            height: bounds.height
        )
        attributed.draw(in: rect)
        return bounds.height
    }

    private static func fittedCenteredFont(
        _ text: String, maxWidth: CGFloat, base: CGFloat, min minSize: CGFloat, weight: UIFont.Weight
    ) -> UIFont {
        var size = base
        while size > minSize, (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width > maxWidth {
            size -= 1.0
        }
        return .systemFont(ofSize: max(size, minSize), weight: weight)
    }

    // MARK: - Palette

    private struct Palette {
        let background: UIColor
        let backgroundBottom: UIColor
        let cardSurface: UIColor
        let cardBorder: UIColor
        let primaryText: UIColor
        let secondaryText: UIColor
        let accent: UIColor
        let left: UIColor
        let right: UIColor
    }

    private static func palette(theme: ShareCardTheme, colorblindMode: Bool) -> Palette {
        switch theme {
        case .light:
            return Palette(
                background: UIColor(red: 0.985, green: 0.988, blue: 0.98, alpha: 1),
                backgroundBottom: UIColor(red: 0.94, green: 0.955, blue: 0.95, alpha: 1),
                cardSurface: UIColor.white.withAlphaComponent(0.92),
                cardBorder: UIColor(red: 0.08, green: 0.12, blue: 0.14, alpha: 0.09),
                primaryText: UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1),
                secondaryText: UIColor(red: 0.35, green: 0.40, blue: 0.45, alpha: 1),
                accent: colorblindMode ? OpenJumpPalette.okabeBlue : UIColor(red: 0.02, green: 0.43, blue: 0.35, alpha: 1),
                left: colorblindMode ? OpenJumpPalette.okabeSkyBlue : UIColor(red: 0.02, green: 0.43, blue: 0.35, alpha: 1),
                right: colorblindMode ? OpenJumpPalette.okabeVermilion : UIColor.systemOrange
            )
        case .dark:
            return Palette(
                background: UIColor(red: 0.055, green: 0.08, blue: 0.095, alpha: 1),
                backgroundBottom: UIColor(red: 0.03, green: 0.045, blue: 0.06, alpha: 1),
                cardSurface: UIColor(red: 0.10, green: 0.14, blue: 0.16, alpha: 0.9),
                cardBorder: UIColor.white.withAlphaComponent(0.10),
                primaryText: UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1),
                secondaryText: UIColor(red: 0.65, green: 0.72, blue: 0.76, alpha: 1),
                accent: colorblindMode ? OpenJumpPalette.okabeSkyBlue : UIColor(red: 0.40, green: 0.82, blue: 0.70, alpha: 1),
                left: colorblindMode ? OpenJumpPalette.okabeSkyBlue : UIColor(red: 0.40, green: 0.82, blue: 0.70, alpha: 1),
                right: colorblindMode ? OpenJumpPalette.okabeVermilion : UIColor.systemOrange
            )
        }
    }
}

/// Live-preview share sheet: format/theme/estimates controls over a
/// deterministic PNG render, exported through the system share sheet via
/// a temporary file that is removed when sharing finishes.
struct ShareCardSheet: View {
    let content: ShareCardContent
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    let colorblindMode: Bool
    let videoContext: VideoExportContext?
    let externalMode: Binding<VideoExportMode>?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var appTheme
    @Environment(\.colorScheme) private var colorScheme
    @State private var internalMode: VideoExportMode
    @State private var videoBusy = false
    @State private var format: ShareCardFormat = .post4x5
    @State private var theme: ShareCardTheme = .light
    @State private var includeEstimates = false
    @State private var photoCrops: [String: ShareCardPhotoCrop] = [:]
    @State private var syncPhotoCrops = true
    @State private var showPhotoCropSheet = false
    @State private var renderedImage: UIImage?
    @State private var sharedFile: SharedPNGFile?
    @State private var tempFileURL: URL?

    struct SharedPNGFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    init(
        content: ShareCardContent,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale,
        colorblindMode: Bool,
        videoContext: VideoExportContext? = nil,
        initialMode: VideoExportMode = .image,
        mode: Binding<VideoExportMode>? = nil
    ) {
        self.content = content
        self.language = language
        self.units = units
        self.locale = locale
        self.colorblindMode = colorblindMode
        self.videoContext = videoContext
        self.externalMode = mode
        let initial = mode?.wrappedValue ?? (videoContext == nil ? .image : initialMode)
        _internalMode = State(initialValue: initial)
    }

    private var modeBinding: Binding<VideoExportMode> {
        externalMode ?? $internalMode
    }

    private var mode: VideoExportMode { modeBinding.wrappedValue }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if videoContext != nil {
                    Picker("", selection: modeBinding) {
                        Text(AppText.string("share.tab.image", language: language)).tag(VideoExportMode.image)
                        Text(AppText.string("share.tab.video", language: language)).tag(VideoExportMode.video)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .disabled(videoBusy)
                    .accessibilityIdentifier("share.mode")
                }
                if mode == .video, let videoContext {
                    ScrollView {
                        VideoExportStudioSection(
                            language: language,
                            locale: locale,
                            colorblindMode: colorblindMode,
                            context: videoContext,
                            lightTheme: Binding(
                                get: { theme == .light },
                                set: { theme = $0 ? .light : .dark }
                            ),
                            onBusyChange: { videoBusy = $0 }
                        )
                        .padding()
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    imageContent
                }
            }
            .navigationTitle(AppText.string(
                mode == .video ? "videoExport.title" : "share.title",
                language: language
            ))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .disabled(videoBusy)
                        .accessibilityIdentifier("share.close")
                }
            }
            .interactiveDismissDisabled(videoBusy || sharedFile != nil)
            .onAppear { updatePreview() }
            .onDisappear { cleanupTempFile() }
            .onChange(of: format) { _ in updatePreview() }
            .onChange(of: theme) { _ in updatePreview() }
            .onChange(of: includeEstimates) { _ in updatePreview() }
            .onChange(of: colorblindMode) { _ in updatePreview() }
            // SwiftUI invokes this action with the view value from before the
            // content update; pass the newly arrived photos explicitly so the
            // preview (and exported PNG) includes them without requiring a
            // format/theme toggle.
            .onChange(of: content.keyPhotos) { photos in updatePreview(photos: photos) }
            .sheet(item: $sharedFile, onDismiss: { cleanupTempFile() }) { file in
                ShareActivityView(items: [file.url])
            }
            .fullScreenCover(isPresented: $showPhotoCropSheet) {
                let items = content.keyPhotos.prefix(ShareCardPhotoLayout.maxPhotos).map { photo in
                    SharePhotoCropItem(
                        id: photo.id,
                        title: AppText.string(photo.role.titleKey, language: language),
                        image: photo.image
                    )
                }
                let cellAspect: CGFloat = {
                    let w = Double(format.size.width)
                    let h = Double(format.size.height)
                    guard let rect = ShareCardPhotoLayout.photoRects(
                        count: items.count,
                        width: w,
                        height: h,
                        margin: w * 0.085,
                        gap: w * 0.03
                    ).first, rect.height > 0 else {
                        return 2.0
                    }
                    return CGFloat(rect.width / rect.height)
                }()
                SharePhotoCropSheet(
                    items: items,
                    targetAspectRatio: cellAspect,
                    showFeetPreset: true,
                    language: language,
                    locale: locale,
                    accent: OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme),
                    initialCrops: photoCrops,
                    initialSyncAll: syncPhotoCrops
                ) { nextCrops, nextSync in
                    photoCrops = nextCrops
                    syncPhotoCrops = nextSync
                    updatePreview()
                }
            }
        }
    }

    private var imageContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let renderedImage {
                    HStack {
                        Spacer(minLength: 0)
                        Image(uiImage: renderedImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 380)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(appTheme.outlineVariant.opacity(0.35), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                            .accessibilityLabel(AppText.string("share.title", language: language))
                            .accessibilityIdentifier("share.preview")
                        Spacer(minLength: 0)
                    }
                }
                Picker(AppText.string("share.format", language: language), selection: $format) {
                    ForEach(ShareCardFormat.allCases) { format in
                        Text(verbatim: format.label).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("share.format")
                Picker(AppText.string("share.theme", language: language), selection: $theme) {
                    Text(AppText.string("settings.light", language: language)).tag(ShareCardTheme.light)
                    Text(AppText.string("settings.dark", language: language)).tag(ShareCardTheme.dark)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("share.theme")
                if !content.keyPhotos.isEmpty && content.bilateralGroup == nil {
                    let accentColor = OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme)
                    let activeCrops = content.keyPhotos.prefix(ShareCardPhotoLayout.maxPhotos).map { photoCrops[$0.id] ?? $0.crop }
                    let allFit = activeCrops.allSatisfy { $0.mode == .fit }
                    let allFeet = !activeCrops.isEmpty && activeCrops.allSatisfy {
                        $0.mode == .fill
                            && abs($0.zoom - ShareCardPhotoCrop.feet.zoom) < 0.08
                            && abs($0.focusY - ShareCardPhotoCrop.feet.focusY) < 0.08
                    }
                    let isCustom = !allFit && !allFeet
                    HStack(spacing: 8) {
                        inlineCropButton(
                            title: AppText.string("share.crop.preset.full", language: language),
                            symbol: "arrow.down.right.and.arrow.up.left",
                            isActive: allFit,
                            accent: accentColor,
                            identifier: "share.crop.inline.full"
                        ) {
                            for photo in content.keyPhotos.prefix(ShareCardPhotoLayout.maxPhotos) {
                                photoCrops[photo.id] = .fit
                            }
                            updatePreview()
                        }
                        inlineCropButton(
                            title: AppText.string("share.crop.preset.feet", language: language),
                            symbol: "figure.walk",
                            isActive: allFeet,
                            accent: accentColor,
                            identifier: "share.crop.inline.feet"
                        ) {
                            for photo in content.keyPhotos.prefix(ShareCardPhotoLayout.maxPhotos) {
                                photoCrops[photo.id] = .feet
                            }
                            updatePreview()
                        }
                        inlineCropButton(
                            title: AppText.string("share.crop.adjust", language: language),
                            symbol: "crop",
                            isActive: isCustom,
                            accent: accentColor,
                            identifier: "share.crop"
                        ) {
                            showPhotoCropSheet = true
                        }
                    }
                }
                if !content.estimates.isEmpty {
                    Toggle(AppText.string("share.includeEstimates", language: language), isOn: $includeEstimates)
                        .accessibilityIdentifier("share.includeEstimates")
                }
                Button {
                    exportAndShare()
                } label: {
                    Label(AppText.string("share.exportPNG", language: language), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .tint(OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme))
                .foregroundStyle(OpenJumpThemeColors.resolve(colorScheme: colorScheme, colorblindMode: colorblindMode).onPrimary)
                .disabled(renderedImage == nil)
                .accessibilityIdentifier("share.export")
            }
            .padding()
        }
    }

    private func inlineCropButton(
        title: String,
        symbol: String,
        isActive: Bool,
        accent: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .background(
                    isActive ? accent : Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func effectivePhotos(_ photos: [ShareCardKeyPhoto]) -> [ShareCardKeyPhoto] {
        photos.map { photo in
            ShareCardKeyPhoto(
                role: photo.role,
                image: photo.image,
                ptsUs: photo.ptsUs,
                crop: photoCrops[photo.id] ?? photo.crop
            )
        }
    }

    private func updatePreview(photos: [ShareCardKeyPhoto]? = nil) {
        let effectiveContent = content.withKeyPhotos(effectivePhotos(photos ?? content.keyPhotos))
        renderedImage = ShareCardRenderer.render(
            content: effectiveContent,
            format: format,
            theme: theme,
            colorblindMode: colorblindMode,
            includeEstimates: includeEstimates,
            units: units,
            locale: locale,
            language: language
        )
    }

    private func exportAndShare() {
        guard let renderedImage,
              let data = renderedImage.pngData() else { return }
        cleanupTempFile()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-share-\(UUID().uuidString).png")
        do {
            try data.write(to: url, options: [.atomic])
            tempFileURL = url
            sharedFile = SharedPNGFile(url: url)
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

/// Thin `UIActivityViewController` bridge (system share sheet).
struct ShareActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let keyWindow = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
            if let anchorView = keyWindow?.rootViewController?.view ?? keyWindow {
                popover.sourceView = anchorView
                popover.sourceRect = CGRect(
                    x: anchorView.bounds.midX,
                    y: anchorView.bounds.midY,
                    width: 1,
                    height: 1
                )
                popover.permittedArrowDirections = []
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
