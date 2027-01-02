#if os(iOS)
import UIKit
import OpenJumpCore

/// Print-friendly PDF renderer for `ReportLayout` produced by the core
/// paginator. The same style-to-font mapping is used for measuring and
/// drawing so page breaks match rendered text pixel-for-pixel.
enum ReportPDFRenderer {
    static func font(for style: ReportTextStyle, colorblindMode: Bool = false, isBold: Bool = false) -> UIFont {
        let base = ReportTheme(colorblindMode: colorblindMode).font(for: style)
        if isBold && style == .tableCell {
            return .monospacedDigitSystemFont(ofSize: base.pointSize, weight: .bold)
        }
        return base
    }

    static func textColor(for style: ReportTextStyle, colorblindMode: Bool = false, tone: ReportTone? = nil) -> UIColor {
        let theme = ReportTheme(colorblindMode: colorblindMode)
        if let tone {
            return theme.color(for: tone)
        }
        switch style {
        case .title: return theme.inkPrimary
        case .subtitle, .caption, .note: return theme.inkSecondary
        case .heading: return theme.inkPrimary
        case .key: return theme.inkSecondary
        case .tableHeader: return theme.inkPrimary
        default: return theme.inkPrimary
        }
    }

    private static func nsAlignment(_ alignment: ReportTextAlignment) -> NSTextAlignment {
        switch alignment {
        case .leading: return .left
        case .center: return .center
        case .trailing: return .right
        }
    }

    static func attributed(
        _ text: String,
        style: ReportTextStyle,
        colorblindMode: Bool = false,
        alignment: ReportTextAlignment = .leading,
        tone: ReportTone? = nil,
        isBold: Bool = false
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = nsAlignment(alignment)
        paragraph.lineSpacing = style == .body || style == .value ? 1.4 : 0.4
        return NSAttributedString(string: text, attributes: [
            .font: font(for: style, colorblindMode: colorblindMode, isBold: isBold),
            .foregroundColor: textColor(for: style, colorblindMode: colorblindMode, tone: tone),
            .paragraphStyle: paragraph,
        ])
    }

    static func measure(_ text: String, style: ReportTextStyle, width: Double) -> Double {
        guard width > 0, !text.isEmpty else { return 1 }
        let bounding = attributed(text, style: style).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return max(ceil(bounding.height), 1)
    }

    static func paginate(_ document: ReportDocument, limits: ReportLimits = .standard) throws -> ReportLayout {
        try ReportPaginator.paginate(document, limits: limits, measure: measure)
    }

    static func render(
        document: ReportDocument,
        layout: ReportLayout,
        generatedAt: Date = Date(),
        images: [String: UIImage] = [:],
        colorblindMode: Bool = false,
        visualStyle: ReportVisualStyle = .modern,
        branding: ReportBranding = .empty,
        locale: Locale = .current
    ) throws -> Data {
        guard !layout.pages.isEmpty else { throw ReportError.empty }
        let theme = ReportTheme(colorblindMode: colorblindMode, visualStyle: visualStyle)
        let brandLogo = branding.logoPNGData.flatMap { UIImage(data: $0) }
        let orgClean = branding.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let format = UIGraphicsPDFRendererFormat()
        // Keep document metadata generic: no athlete name, notes or IDs.
        format.documentInfo = [
            kCGPDFContextTitle as String: "OpenJump report",
            kCGPDFContextAuthor as String: orgClean.isEmpty ? "OpenJump" : orgClean,
            kCGPDFContextCreator as String: "OpenJump iOS",
            kCGPDFContextSubject as String: document.title,
        ]
        let bounds = CGRect(x: 0, y: 0, width: layout.pageSize.width, height: layout.pageSize.height)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        let total = layout.pages.count
        let data = renderer.pdfData { context in
            for (index, page) in layout.pages.enumerated() {
                context.beginPage()
                let cg = context.cgContext

                if index > 0 {
                    ReportVisualDrawers.drawRunningHeader(
                        in: cg,
                        layout: layout,
                        title: document.title,
                        branding: branding,
                        theme: theme
                    )
                }

                // Visual background layer (banners, KPI cards, charts, images, zebra rows, callouts, podium, signature).
                for visual in page.visuals {
                    ReportVisualDrawers.draw(
                        visual: visual,
                        in: cg,
                        theme: theme,
                        images: images,
                        branding: branding,
                        brandLogo: brandLogo,
                        locale: locale
                    )
                }

                // Text foreground layer.
                for item in page.items {
                    let rect = CGRect(x: item.rect.x, y: item.rect.y, width: item.rect.width, height: item.rect.height)
                    cg.saveGState()
                    if item.style == .heading {
                        cg.setFillColor(theme.accent.cgColor)
                        cg.fill(CGRect(x: rect.minX, y: rect.minY + 1, width: 3, height: max(8, rect.height - 2)))
                        let indented = CGRect(x: rect.minX + 8, y: rect.minY, width: max(1, rect.width - 8), height: rect.height)
                        cg.clip(to: indented)
                        attributed(item.text, style: item.style, colorblindMode: colorblindMode, alignment: item.alignment).draw(
                            with: indented,
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            context: nil
                        )
                    } else if item.isBadge {
                        let tone = item.tone ?? .neutral
                        let badgeFont = UIFont.systemFont(ofSize: 7.4, weight: .bold)
                        let measured = (item.text as NSString).size(withAttributes: [.font: badgeFont])
                        let pillW = min(rect.width, measured.width + 10)
                        let pillH = min(max(13, measured.height + 3), max(13, rect.height))
                        let pillX: CGFloat
                        switch item.alignment {
                        case .leading: pillX = rect.minX
                        case .center: pillX = rect.midX - pillW / 2
                        case .trailing: pillX = rect.maxX - pillW
                        }
                        let pillRect = CGRect(x: pillX, y: rect.midY - pillH / 2, width: pillW, height: pillH)
                        let path = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2)
                        cg.addPath(path.cgPath)
                        cg.setFillColor(theme.softBackground(for: tone).cgColor)
                        cg.fillPath()
                        cg.clip(to: pillRect)
                        let style = NSMutableParagraphStyle()
                        style.alignment = .center
                        style.lineBreakMode = .byTruncatingTail
                        NSAttributedString(string: item.text, attributes: [
                            .font: badgeFont,
                            .foregroundColor: theme.color(for: tone),
                            .paragraphStyle: style,
                        ]).draw(
                            with: pillRect.insetBy(dx: 4, dy: max(0, (pillRect.height - measured.height) / 2)),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            context: nil
                        )
                    } else {
                        cg.clip(to: rect)
                        attributed(
                            item.text,
                            style: item.style,
                            colorblindMode: colorblindMode,
                            alignment: item.alignment,
                            tone: item.tone,
                            isBold: item.isBold
                        ).draw(
                            with: rect,
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            context: nil
                        )
                    }
                    cg.restoreGState()
                }

                ReportVisualDrawers.drawFooter(
                    in: cg,
                    layout: layout,
                    documentSubtitle: document.subtitle,
                    generatedAt: generatedAt,
                    branding: branding,
                    pageNumber: index + 1,
                    totalPages: total,
                    theme: theme,
                    locale: locale
                )
            }
        }
        guard !data.isEmpty else { throw ReportError.pdfWriteFailed }
        return data
    }
}
#endif
