import Foundation

/// A4 portrait geometry in PDF points (1/72 inch).
public struct ReportPageSize: Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) throws {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw ReportError.invalidSnapshot
        }
        self.width = width
        self.height = height
    }

    public static let a4 = try! ReportPageSize(width: 595.28, height: 841.89)
}

public struct ReportMargins: Equatable, Sendable {
    public let top: Double
    public let left: Double
    public let bottom: Double
    public let right: Double

    public init(top: Double, left: Double, bottom: Double, right: Double) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public static let standard = ReportMargins(top: 48, left: 40, bottom: 46, right: 40)
}

public enum ReportTextStyle: String, Equatable, Sendable, CaseIterable {
    case title
    case subtitle
    case heading
    case body
    case caption
    case note
    case key
    case value
    case tableHeader
    case tableCell
}

public struct ReportRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

public struct ReportKeyValue: Equatable, Sendable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

// MARK: - Rich Visual Primitives

public enum ReportTone: String, Equatable, Sendable {
    case neutral
    case accent
    case positive
    case warning
    case critical
}

public enum ReportTextAlignment: String, Equatable, Sendable {
    case leading
    case center
    case trailing
}

public enum ReportVisualStyle: String, CaseIterable, Codable, Equatable, Sendable {
    case modern
    case brand
    case print
}

public enum ReportBarOrientation: String, Equatable, Sendable {
    case vertical
    case horizontal
}

public struct ReportTableCell: Equatable, Sendable {
    public let text: String
    public let tone: ReportTone?
    public let isBadge: Bool
    public let isBold: Bool

    public init(
        text: String,
        tone: ReportTone? = nil,
        isBadge: Bool = false,
        isBold: Bool = false
    ) {
        self.text = text
        self.tone = tone
        self.isBadge = isBadge
        self.isBold = isBold
    }
}

public struct ReportRichTable: Equatable, Sendable {
    public let headers: [String]
    public let rows: [[ReportTableCell]]
    public let columnWeights: [Double]
    public let alignments: [ReportTextAlignment]

    public init(
        headers: [String],
        rows: [[ReportTableCell]],
        columnWeights: [Double] = [],
        alignments: [ReportTextAlignment] = []
    ) {
        self.headers = headers
        self.rows = rows
        self.columnWeights = columnWeights
        self.alignments = alignments
    }
}

public struct ReportChartBand: Equatable, Sendable {
    public let minY: Double
    public let maxY: Double
    public let label: String?
    public let tone: ReportTone

    public init(minY: Double, maxY: Double, label: String? = nil, tone: ReportTone = .neutral) {
        self.minY = minY.isFinite ? minY : 0
        self.maxY = maxY.isFinite ? maxY : 0
        self.label = label
        self.tone = tone
    }
}

public struct ReportLineSeries: Equatable, Sendable {
    public let name: String
    public let points: [ReportChartPoint]
    public let colorIndex: Int
    public let dashed: Bool

    public init(name: String, points: [ReportChartPoint], colorIndex: Int, dashed: Bool = false) {
        self.name = name
        self.points = points
        self.colorIndex = colorIndex
        self.dashed = dashed
    }
}

public struct ReportMultiLineChart: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let xAxisLabel: String
    public let yAxisLabel: String
    public let xTickLabels: [String]?
    public let series: [ReportLineSeries]
    public let referenceValue: Double?
    public let referenceLabel: String?

    public init(
        title: String,
        subtitle: String? = nil,
        xAxisLabel: String,
        yAxisLabel: String,
        xTickLabels: [String]? = nil,
        series: [ReportLineSeries],
        referenceValue: Double? = nil,
        referenceLabel: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.xAxisLabel = xAxisLabel
        self.yAxisLabel = yAxisLabel
        self.xTickLabels = xTickLabels
        self.series = series
        self.referenceValue = referenceValue.flatMap { $0.isFinite ? $0 : nil }
        self.referenceLabel = referenceLabel
    }
}

public struct ReportPodiumItem: Equatable, Sendable {
    public let rank: Int
    public let name: String
    public let valueText: String
    public let detail: String?
    public let tone: ReportTone

    public init(
        rank: Int,
        name: String,
        valueText: String,
        detail: String? = nil,
        tone: ReportTone = .accent
    ) {
        self.rank = rank
        self.name = name
        self.valueText = valueText
        self.detail = detail
        self.tone = tone
    }
}

public struct ReportSignatureBlock: Equatable, Sendable {
    public let notesTitle: String?
    public let notes: String?
    public let signedBy: String?
    public let organization: String?
    public let dateText: String?

    public init(
        notesTitle: String? = nil,
        notes: String? = nil,
        signedBy: String? = nil,
        organization: String? = nil,
        dateText: String? = nil
    ) {
        self.notesTitle = notesTitle
        self.notes = notes
        self.signedBy = signedBy
        self.organization = organization
        self.dateText = dateText
    }
}

public struct ReportHeroBanner: Equatable, Sendable {
    public let badge: String
    public let title: String
    public let subtitle: String?
    public let metadata: [String]
    public let statusLabel: String?
    public let statusTone: ReportTone

    public init(
        badge: String,
        title: String,
        subtitle: String? = nil,
        metadata: [String] = [],
        statusLabel: String? = nil,
        statusTone: ReportTone = .neutral
    ) {
        self.badge = badge
        self.title = title
        self.subtitle = subtitle
        self.metadata = metadata
        self.statusLabel = statusLabel
        self.statusTone = statusTone
    }
}

public struct ReportMetricCard: Equatable, Sendable {
    public let label: String
    public let value: String
    public let detail: String?
    public let tone: ReportTone
    public let deltaBadge: String?
    public let deltaTone: ReportTone?

    public init(
        label: String,
        value: String,
        detail: String? = nil,
        tone: ReportTone = .neutral,
        deltaBadge: String? = nil,
        deltaTone: ReportTone? = nil
    ) {
        self.label = label
        self.value = value
        self.detail = detail
        self.tone = tone
        self.deltaBadge = deltaBadge
        self.deltaTone = deltaTone
    }
}

public struct ReportBarItem: Equatable, Sendable {
    public let label: String
    public let value: Double
    public let valueText: String
    public let tone: ReportTone
    public let secondaryText: String?

    public init(
        label: String,
        value: Double,
        valueText: String,
        tone: ReportTone = .accent,
        secondaryText: String? = nil
    ) {
        self.label = label
        self.value = value.isFinite ? value : 0
        self.valueText = valueText
        self.tone = tone
        self.secondaryText = secondaryText
    }
}

public struct ReportBarChart: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let items: [ReportBarItem]
    public let referenceValue: Double?
    public let referenceLabel: String?
    public let orientation: ReportBarOrientation
    public let secondaryReferenceValue: Double?
    public let secondaryReferenceLabel: String?
    public let secondaryReferenceTone: ReportTone

    public init(
        title: String,
        subtitle: String? = nil,
        items: [ReportBarItem],
        referenceValue: Double? = nil,
        referenceLabel: String? = nil,
        orientation: ReportBarOrientation = .vertical,
        secondaryReferenceValue: Double? = nil,
        secondaryReferenceLabel: String? = nil,
        secondaryReferenceTone: ReportTone = .warning
    ) {
        self.title = title
        self.subtitle = subtitle
        self.items = items
        self.referenceValue = referenceValue.flatMap { $0.isFinite ? $0 : nil }
        self.referenceLabel = referenceLabel
        self.orientation = orientation
        self.secondaryReferenceValue = secondaryReferenceValue.flatMap { $0.isFinite ? $0 : nil }
        self.secondaryReferenceLabel = secondaryReferenceLabel
        self.secondaryReferenceTone = secondaryReferenceTone
    }
}

public struct ReportChartPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let label: String?

    public init(x: Double, y: Double, label: String? = nil) {
        self.x = x
        self.y = y
        self.label = label
    }
}

public struct ReportChartSegment: Equatable, Sendable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double
    public let label: String?
    public let dashed: Bool
    public let tone: ReportTone

    public init(
        x1: Double,
        y1: Double,
        x2: Double,
        y2: Double,
        label: String? = nil,
        dashed: Bool = false,
        tone: ReportTone = .accent
    ) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
        self.label = label
        self.dashed = dashed
        self.tone = tone
    }
}

public struct ReportLineChart: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let xAxisLabel: String
    public let yAxisLabel: String
    public let points: [ReportChartPoint]
    public let connectPoints: Bool
    public let segments: [ReportChartSegment]
    public let xTickLabels: [String]?
    public let referenceBand: ReportChartBand?

    public init(
        title: String,
        subtitle: String? = nil,
        xAxisLabel: String,
        yAxisLabel: String,
        points: [ReportChartPoint],
        connectPoints: Bool = true,
        segments: [ReportChartSegment] = [],
        xTickLabels: [String]? = nil,
        referenceBand: ReportChartBand? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.xAxisLabel = xAxisLabel
        self.yAxisLabel = yAxisLabel
        self.points = points
        self.connectPoints = connectPoints
        self.segments = segments
        self.xTickLabels = xTickLabels
        self.referenceBand = referenceBand
    }
}

public struct ReportBilateralItem: Equatable, Sendable {
    public let label: String
    public let leftValue: Double
    public let rightValue: Double
    public let leftText: String
    public let rightText: String
    public let asymmetryText: String?
    public let tone: ReportTone

    public init(
        label: String,
        leftValue: Double,
        rightValue: Double,
        leftText: String,
        rightText: String,
        asymmetryText: String? = nil,
        tone: ReportTone = .neutral
    ) {
        self.label = label
        self.leftValue = leftValue.isFinite ? max(0, leftValue) : 0
        self.rightValue = rightValue.isFinite ? max(0, rightValue) : 0
        self.leftText = leftText
        self.rightText = rightText
        self.asymmetryText = asymmetryText
        self.tone = tone
    }
}

public struct ReportImageItem: Equatable, Sendable {
    public let imageID: String
    public let caption: String
    public let subtitle: String?
    public let aspectRatio: Double

    public init(
        imageID: String,
        caption: String,
        subtitle: String? = nil,
        aspectRatio: Double = 4.0 / 3.0
    ) {
        self.imageID = imageID
        self.caption = caption
        self.subtitle = subtitle
        let valid = aspectRatio.isFinite && aspectRatio > 0.25 && aspectRatio < 4.0
        self.aspectRatio = valid ? aspectRatio : (4.0 / 3.0)
    }
}

public struct ReportMetricBadge: Equatable, Sendable {
    public let text: String
    public let tone: ReportTone

    public init(text: String, tone: ReportTone) {
        self.text = text
        self.tone = tone
    }
}

public struct ReportHeroMetric: Equatable, Sendable {
    public let label: String
    public let value: String
    public let uncertainty: String?
    public let subtitle: String?
    public let badges: [ReportMetricBadge]
    public let tone: ReportTone
    public let compact: Bool

    public init(
        label: String,
        value: String,
        uncertainty: String? = nil,
        subtitle: String? = nil,
        badges: [ReportMetricBadge] = [],
        tone: ReportTone = .accent,
        compact: Bool = false
    ) {
        self.label = label
        self.value = value
        self.uncertainty = uncertainty
        self.subtitle = subtitle
        self.badges = badges
        self.tone = tone
        self.compact = compact
    }
}

public struct ReportPhaseSegment: Equatable, Sendable {
    public let label: String
    public let durationText: String
    public let fraction: Double
    public let tone: ReportTone

    public init(label: String, durationText: String, fraction: Double, tone: ReportTone) {
        self.label = label
        self.durationText = durationText
        self.fraction = fraction.isFinite ? max(0.01, fraction) : 0.01
        self.tone = tone
    }
}

public struct ReportPhaseMarker: Equatable, Sendable {
    public let label: String
    public let detailText: String
    public let position: Double

    public init(label: String, detailText: String, position: Double) {
        self.label = label
        self.detailText = detailText
        self.position = position.isFinite ? min(1, max(0, position)) : 0
    }
}

public struct ReportPhaseTimeline: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let phases: [ReportPhaseSegment]
    public let markers: [ReportPhaseMarker]

    public init(
        title: String,
        subtitle: String? = nil,
        phases: [ReportPhaseSegment],
        markers: [ReportPhaseMarker] = []
    ) {
        self.title = title
        self.subtitle = subtitle
        self.phases = phases
        self.markers = markers
    }
}

public struct ReportCallout: Equatable, Sendable {
    public let title: String?
    public let text: String
    public let tone: ReportTone
    public let compact: Bool

    public init(title: String? = nil, text: String, tone: ReportTone = .neutral, compact: Bool = false) {
        self.title = title
        self.text = text
        self.tone = tone
        self.compact = compact
    }
}

/// Presentation-agnostic report content. Builders put user-facing localized
/// strings here; the paginator only needs a text-height measuring closure, so
/// layout is deterministic and testable on Linux without UIKit.
public indirect enum ReportBlock: Equatable, Sendable {
    case title(String)
    case subtitle(String)
    case heading(String)
    case paragraph(String)
    case note(String)
    case keyValues([ReportKeyValue])
    case table(headers: [String], rows: [[String]], columnWeights: [Double])
    case richTable(ReportRichTable)
    case spacer(Double)
    case heroBanner(ReportHeroBanner)
    case heroMetric(ReportHeroMetric)
    case phaseTimeline(ReportPhaseTimeline)
    case kpiGrid([ReportMetricCard], columns: Int)
    case barChart(ReportBarChart)
    case lineChart(ReportLineChart)
    case multiLineChart(ReportMultiLineChart)
    case bilateralBars([ReportBilateralItem])
    case imageGrid([ReportImageItem], columns: Int, maxHeight: Double)
    case callout(ReportCallout)
    case podium([ReportPodiumItem])
    case signature(ReportSignatureBlock)
    case divider
    case pageBreak
    case keepTogether([ReportBlock])
    case columns(left: [ReportBlock], right: [ReportBlock], split: Double = 0.52, gap: Double = 12)
}

public struct ReportDocument: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let blocks: [ReportBlock]

    public init(title: String, subtitle: String? = nil, blocks: [ReportBlock]) {
        self.title = title
        self.subtitle = subtitle
        self.blocks = blocks
    }
}

public struct ReportLimits: Equatable, Sendable {
    public let maxPages: Int
    public let maxMeasurements: Int
    public let maxMobility: Int
    public let maxAngles: Int
    public let maxFVP: Int
    public let maxEncoder: Int

    public init(
        maxPages: Int = 30,
        maxMeasurements: Int = 80,
        maxMobility: Int = 12,
        maxAngles: Int = 12,
        maxFVP: Int = 12,
        maxEncoder: Int = 20
    ) {
        self.maxPages = max(1, maxPages)
        self.maxMeasurements = max(1, maxMeasurements)
        self.maxMobility = max(1, maxMobility)
        self.maxAngles = max(1, maxAngles)
        self.maxFVP = max(1, maxFVP)
        self.maxEncoder = max(1, maxEncoder)
    }

    public static let standard = ReportLimits()
}

public enum ReportError: Error, Equatable, CustomStringConvertible, Sendable {
    case tooLarge
    case empty
    case invalidSnapshot
    case pdfWriteFailed

    public var description: String {
        switch self {
        case .tooLarge: return "The report is too large to render."
        case .empty: return "There is no data for this report."
        case .invalidSnapshot: return "The report snapshot is invalid."
        case .pdfWriteFailed: return "The PDF could not be written."
        }
    }
}

public struct ReportDrawItem: Equatable, Sendable {
    public let text: String
    public let rect: ReportRect
    public let style: ReportTextStyle
    public let alignment: ReportTextAlignment
    public let tone: ReportTone?
    public let isBadge: Bool
    public let isBold: Bool

    public init(
        text: String,
        rect: ReportRect,
        style: ReportTextStyle,
        alignment: ReportTextAlignment = .leading,
        tone: ReportTone? = nil,
        isBadge: Bool = false,
        isBold: Bool = false
    ) {
        self.text = text
        self.rect = rect
        self.style = style
        self.alignment = alignment
        self.tone = tone
        self.isBadge = isBadge
        self.isBold = isBold
    }
}

public enum ReportVisualKind: Equatable, Sendable {
    case heroBanner(ReportHeroBanner)
    case heroMetric(ReportHeroMetric)
    case phaseTimeline(ReportPhaseTimeline)
    case kpiRow([ReportMetricCard], columns: Int)
    case barChart(ReportBarChart)
    case lineChart(ReportLineChart)
    case multiLineChart(ReportMultiLineChart)
    case bilateralItem(ReportBilateralItem)
    case imageRow([ReportImageItem], columns: Int)
    case callout(ReportCallout)
    case podium([ReportPodiumItem])
    case signature(ReportSignatureBlock)
    case divider
    case tableRowBackground(isHeader: Bool, isAlternate: Bool)
    case keyValueCardBackground
}

public struct ReportVisualItem: Equatable, Sendable {
    public let rect: ReportRect
    public let kind: ReportVisualKind

    public init(rect: ReportRect, kind: ReportVisualKind) {
        self.rect = rect
        self.kind = kind
    }
}

public struct ReportPage: Equatable, Sendable {
    public let items: [ReportDrawItem]
    public let visuals: [ReportVisualItem]

    public init(items: [ReportDrawItem], visuals: [ReportVisualItem] = []) {
        self.items = items
        self.visuals = visuals
    }
}

public struct ReportLayout: Equatable, Sendable {
    public let pages: [ReportPage]
    public let pageSize: ReportPageSize
    public let margins: ReportMargins

    public var contentRect: ReportRect {
        ReportRect(
            x: margins.left,
            y: margins.top,
            width: pageSize.width - margins.left - margins.right,
            height: pageSize.height - margins.top - margins.bottom
        )
    }

    public init(pages: [ReportPage], pageSize: ReportPageSize, margins: ReportMargins) {
        self.pages = pages
        self.pageSize = pageSize
        self.margins = margins
    }
}

/// Text-height dependency injected by the renderer (UIKit on iOS, a
/// deterministic stub on Linux). Width is in points.
public typealias ReportTextMeasurer = (_ text: String, _ style: ReportTextStyle, _ width: Double) -> Double

/// Core paginator for report documents. Places text blocks, tables and rich
/// visual components while keeping every emitted rect strictly inside the
/// content box, repeating table headers across page breaks, and keeping
/// headings attached to following content.
public enum ReportPaginator {
    private static let titleAfter: Double = 10
    private static let subtitleBefore: Double = 0
    private static let subtitleAfter: Double = 8
    private static let headingBefore: Double = 12
    private static let headingAfter: Double = 5
    private static let paragraphAfter: Double = 6
    private static let noteBefore: Double = 4
    private static let noteAfter: Double = 8
    private static let keyValueGap: Double = 2
    private static let keyValueAfter: Double = 8
    private static let tableBefore: Double = 4
    private static let tableAfter: Double = 10
    private static let tableHeaderBottomPad: Double = 4
    private static let tableCellBottomPad: Double = 6
    private static let keyColumnFraction: Double = 0.34
    private static let keyValueMinimumHeight: Double = 14

    private static let heroBannerAfter: Double = 12
    private static let heroMetricCompactHeight: Double = 112
    private static let phaseTimelineHeight: Double = 88
    private static let kpiRowHeight: Double = 72
    private static let kpiRowGap: Double = 8
    private static let kpiAfter: Double = 8
    private static let barChartHeight: Double = 172
    private static let horizontalBarMaxPerChunk: Int = 12
    private static let lineChartHeight: Double = 194
    private static let multiLineChartHeight: Double = 208
    private static let chartAfter: Double = 10
    private static let bilateralRowHeight: Double = 36
    private static let bilateralRowGap: Double = 6
    private static let bilateralAfter: Double = 8
    private static let imageGridGap: Double = 10
    private static let imageCaptionHeight: Double = 26
    private static let imageGridAfter: Double = 10
    private static let calloutAfter: Double = 8
    private static let podiumHeight: Double = 78
    private static let podiumAfter: Double = 8
    private static let dividerHeight: Double = 12
    private static let columnsAfter: Double = 8
    private static let signatureAfter: Double = 8

    public static func paginate(
        _ document: ReportDocument,
        pageSize: ReportPageSize = .a4,
        margins: ReportMargins = .standard,
        limits: ReportLimits = .standard,
        measure: ReportTextMeasurer
    ) throws -> ReportLayout {
        let content = ReportRect(
            x: margins.left,
            y: margins.top,
            width: pageSize.width - margins.left - margins.right,
            height: pageSize.height - margins.top - margins.bottom
        )
        guard content.width >= 80, content.height >= 80 else { throw ReportError.invalidSnapshot }
        let bottom = content.maxY
        var pages: [ReportPage] = []
        var current: [ReportDrawItem] = []
        var currentVisuals: [ReportVisualItem] = []
        var y = content.y

        func atTop() -> Bool { y <= content.y + 0.001 }

        func startNewPage() throws {
            if !current.isEmpty || !currentVisuals.isEmpty {
                pages.append(ReportPage(items: current, visuals: currentVisuals))
            }
            guard pages.count < limits.maxPages else { throw ReportError.tooLarge }
            current = []
            currentVisuals = []
            y = content.y
        }

        func ensureSpace(_ height: Double) throws {
            if height > content.height + 0.001 { throw ReportError.tooLarge }
            if y + height > bottom + 0.001, !atTop() {
                try startNewPage()
            }
        }

        func heroHeight(for banner: ReportHeroBanner) -> Double {
            var h = 76.0
            if let subtitle = banner.subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                h += 14
            }
            if !banner.metadata.isEmpty {
                h += 16
            }
            return min(content.height, max(84, min(116, h)))
        }

        func calloutHeight(for callout: ReportCallout) -> Double {
            if callout.compact {
                let textHeight = max(measure(callout.text, .caption, max(40, content.width - 24)), 10)
                let titleHeight = (callout.title?.isEmpty == false) ? 13.0 : 0.0
                return min(content.height, titleHeight + textHeight + 12)
            }
            let textHeight = max(measure(callout.text, .note, max(40, content.width - 28)), 12)
            let titleHeight = (callout.title?.isEmpty == false) ? 16.0 : 0.0
            return min(content.height, titleHeight + textHeight + 20)
        }

        func barChartHeight(for chart: ReportBarChart) -> Double {
            switch chart.orientation {
            case .vertical:
                return min(content.height, Self.barChartHeight)
            case .horizontal:
                let chunkCount = min(horizontalBarMaxPerChunk, max(1, chart.items.count))
                let extraRef = (chart.referenceValue != nil || chart.secondaryReferenceValue != nil) ? 12.0 : 0.0
                return min(content.height, max(96, 48 + extraRef + Double(chunkCount) * 24))
            }
        }

        func signatureHeight(for sig: ReportSignatureBlock) -> Double {
            var h = 0.0
            if let notes = sig.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let titleH = (sig.notesTitle?.isEmpty == false) ? 15.0 : 0.0
                let bodyH = max(measure(notes, .note, max(40, content.width - 28)), 14)
                h += titleH + bodyH + 18
            }
            let hasFooter = (sig.signedBy?.isEmpty == false)
                || (sig.organization?.isEmpty == false)
                || (sig.dateText?.isEmpty == false)
            if hasFooter {
                if h > 0 { h += 8 }
                h += 24
            }
            return min(content.height, max(24, h))
        }

        func richRowHeight(_ cells: [ReportTableCell], widths: [Double], style: ReportTextStyle) -> Double {
            var maxHeight: Double = 1
            for (col, width) in widths.enumerated() {
                let cell = col < cells.count ? cells[col] : ReportTableCell(text: "")
                let trimmed = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let hPad = cell.isBadge ? 14.0 : 8.0
                    let measured = measure(trimmed, style, max(1, width - hPad))
                    maxHeight = max(maxHeight, cell.isBadge ? max(14, measured + 2) : measured)
                }
            }
            return maxHeight
        }

        func probeSinglePageHeight(_ innerBlocks: [ReportBlock], width: Double) -> Double? {
            guard width >= 80,
                  let subSize = try? ReportPageSize(width: width + margins.left + margins.right, height: pageSize.height),
                  let probe = try? paginate(
                    ReportDocument(title: document.title, subtitle: document.subtitle, blocks: innerBlocks),
                    pageSize: subSize,
                    margins: margins,
                    limits: ReportLimits(maxPages: 2),
                    measure: measure
                  ),
                  probe.pages.count == 1 else {
                return nil
            }
            let page = probe.pages[0]
            let maxItemY = page.items.map(\.rect.maxY).max() ?? probe.contentRect.y
            let maxVisY = page.visuals.map(\.rect.maxY).max() ?? probe.contentRect.y
            return max(0, max(maxItemY, maxVisY) - probe.contentRect.y)
        }

        func imageRowHeight(for items: [ReportImageItem], columns: Int, maxHeight: Double) -> Double {
            let cols = max(1, min(3, columns))
            let totalGap = imageGridGap * Double(max(0, cols - 1))
            let cellWidth = max(40, (content.width - totalGap) / Double(cols))
            let safeMax = max(60, min(maxHeight, content.height - imageCaptionHeight - 4))
            let maxImgHeight = items.map { item -> Double in
                min(safeMax, cellWidth / item.aspectRatio)
            }.max() ?? safeMax
            return min(content.height, maxImgHeight + imageCaptionHeight)
        }

        func addText(_ text: String, style: ReportTextStyle, x: Double = content.x, width: Double, spacingAfter: Double) throws {
            let trimmed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard !trimmed.isEmpty else { return }
            let fullHeight = max(measure(trimmed, style, width), 1)
            if fullHeight <= content.height + 0.001, y + fullHeight <= bottom + 0.001 {
                current.append(ReportDrawItem(
                    text: trimmed,
                    rect: ReportRect(x: x, y: y, width: width, height: fullHeight),
                    style: style
                ))
                y += fullHeight + spacingAfter
                return
            }
            var remainingText = trimmed
            while !remainingText.isEmpty {
                let available = bottom - y
                if available < 12, !atTop() {
                    try startNewPage()
                    continue
                }
                let chunkLimit = atTop() ? content.height : available
                let chunk = largestPrefix(of: remainingText, style: style, width: width, maxHeight: chunkLimit, measure: measure)
                if chunk.isEmpty {
                    if atTop() {
                        throw ReportError.tooLarge
                    }
                    try startNewPage()
                    continue
                }
                let height = max(measure(chunk, style, width), 1)
                current.append(ReportDrawItem(
                    text: chunk,
                    rect: ReportRect(x: x, y: y, width: width, height: height),
                    style: style
                ))
                y += height
                remainingText = String(remainingText.dropFirst(chunk.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !remainingText.isEmpty {
                    y += 2
                    if y >= bottom {
                        try startNewPage()
                    }
                } else {
                    y += spacingAfter
                }
            }
        }

        func lookaheadHeight(_ block: ReportBlock?, width: Double) -> Double {
            guard let block else { return 0 }
            switch block {
            case .paragraph(let text):
                return min(measure(text, .body, width), 48)
            case .note(let text):
                return noteBefore + min(measure(text, .note, width), 40)
            case .table(let headers, let rows, let weights):
                guard !headers.isEmpty else { return 0 }
                let safeWeights = weights.isEmpty ? Array(repeating: 1, count: headers.count) : weights
                guard safeWeights.count == headers.count else { return 0 }
                let widths = columnWidths(contentWidth: width, weights: safeWeights)
                let maxHeader = zip(headers, widths).map { measure($0.0, .tableHeader, max(1, $0.1 - 6)) }.max() ?? 12
                let firstRow = rows.first?.enumerated().map { col, cell -> Double in
                    let cellWidth = col < widths.count ? widths[col] : width
                    return cell.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? 1
                        : measure(cell, .tableCell, max(1, cellWidth - 6))
                }.max() ?? 0
                return tableBefore + maxHeader + tableHeaderBottomPad + firstRow + tableCellBottomPad
            case .keyValues(let pairs):
                guard let first = pairs.first else { return 0 }
                let keyWidth = max(1, width * keyColumnFraction - 8)
                let rowHeight = max(
                    keyValueMinimumHeight,
                    max(measure(first.key, .key, keyWidth), measure(first.value, .value, width * (1 - keyColumnFraction)))
                )
                return tableBefore + rowHeight + keyValueGap
            case .title(let text): return measure(text, .title, width)
            case .subtitle(let text): return measure(text, .subtitle, width)
            case .heading(let text): return headingBefore + measure(text, .heading, width) + headingAfter
            case .spacer(let height): return height
            case .heroBanner(let banner): return heroHeight(for: banner)
            case .heroMetric(let metric): return metric.compact ? heroMetricCompactHeight : lineChartHeight
            case .phaseTimeline(let timeline): return timeline.phases.isEmpty ? 0 : phaseTimelineHeight
            case .kpiGrid(let cards, _): return cards.isEmpty ? 0 : kpiRowHeight
            case .barChart(let chart): return barChartHeight(for: chart)
            case .lineChart: return lineChartHeight
            case .multiLineChart: return multiLineChartHeight
            case .bilateralBars(let items): return items.isEmpty ? 0 : bilateralRowHeight
            case .imageGrid(let items, let columns, let maxHeight):
                guard !items.isEmpty else { return 0 }
                let cols = max(1, min(3, columns))
                return imageRowHeight(for: Array(items.prefix(cols)), columns: cols, maxHeight: maxHeight)
            case .callout(let callout): return calloutHeight(for: callout)
            case .richTable(let rich):
                guard !rich.headers.isEmpty else { return 0 }
                let safeWeights = rich.columnWeights.isEmpty ? Array(repeating: 1, count: rich.headers.count) : rich.columnWeights
                guard safeWeights.count == rich.headers.count else { return 0 }
                let widths = columnWidths(contentWidth: width, weights: safeWeights)
                let maxHeader = zip(rich.headers, widths).map { measure($0.0, .tableHeader, max(1, $0.1 - 8)) }.max() ?? 12
                let firstRow = rich.rows.first.map { richRowHeight($0, widths: widths, style: .tableCell) } ?? 0
                return tableBefore + maxHeader + 8 + firstRow + 7
            case .podium(let items): return items.isEmpty ? 0 : podiumHeight
            case .signature(let sig): return signatureHeight(for: sig)
            case .divider: return dividerHeight
            case .pageBreak: return 0
            case .keepTogether(let inner):
                if let h = probeSinglePageHeight(inner, width: width) { return h }
                return lookaheadHeight(inner.first, width: width)
            case .columns(let left, let right, let split, let gap):
                let clamped = min(0.75, max(0.25, split.isFinite ? split : 0.52))
                let safeGap = max(4, gap.isFinite ? gap : 12)
                let leftW = (width - safeGap) * clamped
                let rightW = width - safeGap - leftW
                let lh = probeSinglePageHeight(left, width: leftW) ?? lookaheadHeight(left.first, width: leftW)
                let rh = probeSinglePageHeight(right, width: rightW) ?? lookaheadHeight(right.first, width: rightW)
                return max(lh, rh)
            }
        }

        func emitBlocks(_ blockList: [ReportBlock]) throws {
            for (index, block) in blockList.enumerated() {
                switch block {
                case .title(let text):
                    try addText(text, style: .title, width: content.width, spacingAfter: titleAfter)
                case .subtitle(let text):
                    if index > 0 { y += subtitleBefore }
                    try addText(text, style: .subtitle, width: content.width, spacingAfter: subtitleAfter)
                case .heading(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let height = max(measure(trimmed, .heading, max(1, content.width - 8)), 1)
                    let nextBlock = index + 1 < blockList.count ? blockList[index + 1] : nil
                    let nextMin = lookaheadHeight(nextBlock, width: content.width)
                    if y + headingBefore + height + headingAfter + nextMin > bottom + 0.001, !atTop() {
                        try startNewPage()
                    } else if !atTop() {
                        y += headingBefore
                    }
                    try ensureSpace(height)
                    current.append(ReportDrawItem(
                        text: trimmed,
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: height),
                        style: .heading
                    ))
                    y += height + headingAfter
                case .paragraph(let text):
                    try addText(text, style: .body, width: content.width, spacingAfter: paragraphAfter)
                case .note(let text):
                    if !atTop() { y += noteBefore }
                    try addText(text, style: .note, width: content.width, spacingAfter: noteAfter)
                case .keyValues(let pairs):
                    guard !pairs.isEmpty else { continue }
                    if !atTop() { y += tableBefore }
                    let innerX = content.x + 8
                    let innerWidth = max(40, content.width - 16)
                    let keyWidth = innerWidth * keyColumnFraction
                    let valueWidth = innerWidth - keyWidth
                    var cardTopY = y
                    var cardHasRows = false
                    func flushCardBackground() {
                        guard cardHasRows else { return }
                        let bgHeight = max(0, y - keyValueGap - cardTopY)
                        if bgHeight > 1 {
                            currentVisuals.append(ReportVisualItem(
                                rect: ReportRect(x: content.x, y: cardTopY - 2, width: content.width, height: bgHeight + 4),
                                kind: .keyValueCardBackground
                            ))
                        }
                        cardHasRows = false
                    }
                    for pair in pairs {
                        let trimmedKey = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedValue = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
                        let keyHeight = trimmedKey.isEmpty ? 0 : max(measure(trimmedKey, .key, max(1, keyWidth - 8)), 1)
                        let valueHeight = trimmedValue.isEmpty ? 0 : max(measure(trimmedValue, .value, valueWidth), 1)
                        let rowHeight = max(max(keyHeight, valueHeight), keyValueMinimumHeight)
                        if y + rowHeight > bottom + 0.001, !atTop() {
                            flushCardBackground()
                            try startNewPage()
                            cardTopY = y
                        }
                        if rowHeight > content.height + 0.001 { throw ReportError.tooLarge }
                        if !cardHasRows { cardTopY = y }
                        if !trimmedKey.isEmpty {
                            current.append(ReportDrawItem(
                                text: trimmedKey,
                                rect: ReportRect(x: innerX, y: y, width: keyWidth - 8, height: rowHeight),
                                style: .key
                            ))
                        }
                        if !trimmedValue.isEmpty {
                            current.append(ReportDrawItem(
                                text: trimmedValue,
                                rect: ReportRect(x: innerX + keyWidth, y: y, width: valueWidth, height: rowHeight),
                                style: .value
                            ))
                        }
                        cardHasRows = true
                        y += rowHeight + keyValueGap
                    }
                    flushCardBackground()
                    y += keyValueAfter - keyValueGap
                case .table(let headers, let rows, let columnWeights):
                    if headers.isEmpty {
                        guard rows.isEmpty else { throw ReportError.invalidSnapshot }
                        continue
                    }
                    let weights: [Double]
                    if columnWeights.isEmpty {
                        weights = Array(repeating: 1, count: headers.count)
                    } else {
                        guard columnWeights.count == headers.count else { throw ReportError.invalidSnapshot }
                        weights = columnWeights
                    }
                    let widths = columnWidths(contentWidth: content.width, weights: weights)
                    func rowHeight(_ cells: [String], style: ReportTextStyle) -> Double {
                        var maxHeight: Double = 1
                        for (col, width) in widths.enumerated() {
                            let text = col < cells.count ? cells[col] : ""
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                maxHeight = max(maxHeight, measure(trimmed, style, max(1, width - 6)))
                            }
                        }
                        return maxHeight
                    }
                    func drawRow(
                        _ cells: [String],
                        style: ReportTextStyle,
                        height: Double,
                        topPad: Double,
                        bottomPad: Double,
                        isHeader: Bool,
                        isAlternate: Bool
                    ) {
                        let totalPad = topPad + bottomPad
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(
                                x: content.x,
                                y: y,
                                width: content.width,
                                height: height + max(0, totalPad - 1)
                            ),
                            kind: .tableRowBackground(isHeader: isHeader, isAlternate: isAlternate)
                        ))
                        var x = content.x
                        for (col, width) in widths.enumerated() {
                            let text = col < cells.count ? cells[col] : ""
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                current.append(ReportDrawItem(
                                    text: trimmed,
                                    rect: ReportRect(x: x + 3, y: y + topPad, width: width - 6, height: height),
                                    style: style
                                ))
                            }
                            x += width
                        }
                        y += height + totalPad
                    }
                    let headerHeight = rowHeight(headers, style: .tableHeader)
                    let headerBlockHeight = headerHeight + tableHeaderBottomPad
                    let firstRowHeight = rows.first.map { rowHeight($0, style: .tableCell) + tableCellBottomPad } ?? 0
                    guard headerBlockHeight + firstRowHeight <= content.height + 0.001 || rows.isEmpty else {
                        throw ReportError.tooLarge
                    }
                    if !atTop() {
                        if y + tableBefore + headerBlockHeight + firstRowHeight > bottom + 0.001 {
                            try startNewPage()
                        } else {
                            y += tableBefore
                        }
                    }
                    try ensureSpace(headerBlockHeight + firstRowHeight)
                    drawRow(headers, style: .tableHeader, height: headerHeight, topPad: 2, bottomPad: 2, isHeader: true, isAlternate: false)
                    for (rowIdx, row) in rows.enumerated() {
                        let height = rowHeight(row, style: .tableCell)
                        let blockHeight = height + tableCellBottomPad
                        guard headerBlockHeight + blockHeight <= content.height + 0.001 else {
                            throw ReportError.tooLarge
                        }
                        if y + blockHeight > bottom + 0.001 {
                            try startNewPage()
                            let repeatedHeaderHeight = rowHeight(headers, style: .tableHeader)
                            drawRow(headers, style: .tableHeader, height: repeatedHeaderHeight, topPad: 2, bottomPad: 2, isHeader: true, isAlternate: false)
                        }
                        drawRow(row, style: .tableCell, height: height, topPad: 3, bottomPad: 3, isHeader: false, isAlternate: !rowIdx.isMultiple(of: 2))
                    }
                    y += tableAfter
                case .richTable(let rich):
                    if rich.headers.isEmpty {
                        guard rich.rows.isEmpty else { throw ReportError.invalidSnapshot }
                        continue
                    }
                    let weights: [Double]
                    if rich.columnWeights.isEmpty {
                        weights = Array(repeating: 1, count: rich.headers.count)
                    } else {
                        guard rich.columnWeights.count == rich.headers.count else { throw ReportError.invalidSnapshot }
                        weights = rich.columnWeights
                    }
                    let widths = columnWidths(contentWidth: content.width, weights: weights)
                    func align(for col: Int) -> ReportTextAlignment {
                        col < rich.alignments.count ? rich.alignments[col] : .leading
                    }
                    let hTopPad = 4.0
                    let hBotPad = 4.0
                    let cTopPad = 3.5
                    let cBotPad = 3.5
                    func headerRowHeight() -> Double {
                        var maxH: Double = 1
                        for (col, width) in widths.enumerated() {
                            let text = col < rich.headers.count ? rich.headers[col] : ""
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                maxH = max(maxH, measure(trimmed, .tableHeader, max(1, width - 8)))
                            }
                        }
                        return maxH
                    }
                    func drawHeader(height: Double) {
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(x: content.x, y: y, width: content.width, height: height + hTopPad + hBotPad),
                            kind: .tableRowBackground(isHeader: true, isAlternate: false)
                        ))
                        var x = content.x
                        for (col, width) in widths.enumerated() {
                            let text = col < rich.headers.count ? rich.headers[col] : ""
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                current.append(ReportDrawItem(
                                    text: trimmed,
                                    rect: ReportRect(x: x + 4, y: y + hTopPad, width: max(1, width - 8), height: height),
                                    style: .tableHeader,
                                    alignment: align(for: col)
                                ))
                            }
                            x += width
                        }
                        y += height + hTopPad + hBotPad
                    }
                    func drawRichRow(_ cells: [ReportTableCell], height: Double, isAlternate: Bool) {
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(x: content.x, y: y, width: content.width, height: height + cTopPad + cBotPad),
                            kind: .tableRowBackground(isHeader: false, isAlternate: isAlternate)
                        ))
                        var x = content.x
                        for (col, width) in widths.enumerated() {
                            let cell = col < cells.count ? cells[col] : ReportTableCell(text: "")
                            let trimmed = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                current.append(ReportDrawItem(
                                    text: trimmed,
                                    rect: ReportRect(x: x + 4, y: y + cTopPad, width: max(1, width - 8), height: height),
                                    style: .tableCell,
                                    alignment: align(for: col),
                                    tone: cell.tone,
                                    isBadge: cell.isBadge,
                                    isBold: cell.isBold
                                ))
                            }
                            x += width
                        }
                        y += height + cTopPad + cBotPad
                    }
                    let hHeight = headerRowHeight()
                    let hBlock = hHeight + hTopPad + hBotPad
                    let firstH = rich.rows.first.map { richRowHeight($0, widths: widths, style: .tableCell) + cTopPad + cBotPad } ?? 0
                    guard hBlock + firstH <= content.height + 0.001 || rich.rows.isEmpty else {
                        throw ReportError.tooLarge
                    }
                    if !atTop() {
                        if y + tableBefore + hBlock + firstH > bottom + 0.001 {
                            try startNewPage()
                        } else {
                            y += tableBefore
                        }
                    }
                    try ensureSpace(hBlock + firstH)
                    drawHeader(height: hHeight)
                    for (rowIdx, row) in rich.rows.enumerated() {
                        let rHeight = richRowHeight(row, widths: widths, style: .tableCell)
                        let rBlock = rHeight + cTopPad + cBotPad
                        guard hBlock + rBlock <= content.height + 0.001 else {
                            throw ReportError.tooLarge
                        }
                        if y + rBlock > bottom + 0.001 {
                            try startNewPage()
                            drawHeader(height: headerRowHeight())
                        }
                        drawRichRow(row, height: rHeight, isAlternate: !rowIdx.isMultiple(of: 2))
                    }
                    y += tableAfter
                case .spacer(let height):
                    let safe = height.isFinite ? max(0, height) : 0
                    guard safe > 0 else { continue }
                    y = min(bottom, y + safe)
                case .heroBanner(let banner):
                    let height = heroHeight(for: banner)
                    try ensureSpace(height)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: height),
                        kind: .heroBanner(banner)
                    ))
                    y += height + heroBannerAfter
                case .heroMetric(let metric):
                    let height = metric.compact ? heroMetricCompactHeight : lineChartHeight
                    try ensureSpace(height)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: height),
                        kind: .heroMetric(metric)
                    ))
                    y += height + chartAfter
                case .phaseTimeline(let timeline):
                    guard !timeline.phases.isEmpty else { continue }
                    try ensureSpace(phaseTimelineHeight)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: phaseTimelineHeight),
                        kind: .phaseTimeline(timeline)
                    ))
                    y += phaseTimelineHeight + chartAfter
                case .kpiGrid(let cards, let columns):
                    guard !cards.isEmpty else { continue }
                    let cols = max(2, min(4, columns))
                    var cursor = 0
                    while cursor < cards.count {
                        let slice = Array(cards[cursor..<min(cursor + cols, cards.count)])
                        try ensureSpace(kpiRowHeight)
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(x: content.x, y: y, width: content.width, height: kpiRowHeight),
                            kind: .kpiRow(slice, columns: cols)
                        ))
                        cursor += cols
                        y += kpiRowHeight + (cursor < cards.count ? kpiRowGap : kpiAfter)
                    }
                case .barChart(let chart):
                    guard !chart.items.isEmpty else { continue }
                    if chart.orientation == .horizontal && chart.items.count > horizontalBarMaxPerChunk {
                        var cursor = 0
                        let totalChunks = Int(ceil(Double(chart.items.count) / Double(horizontalBarMaxPerChunk)))
                        var chunkIndex = 1
                        while cursor < chart.items.count {
                            let end = min(cursor + horizontalBarMaxPerChunk, chart.items.count)
                            let slice = Array(chart.items[cursor..<end])
                            let suffix = "\(chunkIndex)/\(totalChunks)"
                            let sub = chart.subtitle.map { "\($0) · \(suffix)" } ?? suffix
                            let subChart = ReportBarChart(
                                title: chart.title,
                                subtitle: sub,
                                items: slice,
                                referenceValue: chart.referenceValue,
                                referenceLabel: chart.referenceLabel,
                                orientation: .horizontal,
                                secondaryReferenceValue: chart.secondaryReferenceValue,
                                secondaryReferenceLabel: chart.secondaryReferenceLabel,
                                secondaryReferenceTone: chart.secondaryReferenceTone
                            )
                            let h = barChartHeight(for: subChart)
                            try ensureSpace(h)
                            currentVisuals.append(ReportVisualItem(
                                rect: ReportRect(x: content.x, y: y, width: content.width, height: h),
                                kind: .barChart(subChart)
                            ))
                            cursor = end
                            chunkIndex += 1
                            y += h + chartAfter
                        }
                    } else {
                        let h = barChartHeight(for: chart)
                        try ensureSpace(h)
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(x: content.x, y: y, width: content.width, height: h),
                            kind: .barChart(chart)
                        ))
                        y += h + chartAfter
                    }
                case .lineChart(let chart):
                    guard !chart.points.isEmpty || !chart.segments.isEmpty else { continue }
                    try ensureSpace(lineChartHeight)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: lineChartHeight),
                        kind: .lineChart(chart)
                    ))
                    y += lineChartHeight + chartAfter
                case .multiLineChart(let chart):
                    guard chart.series.contains(where: { !$0.points.isEmpty }) else { continue }
                    try ensureSpace(multiLineChartHeight)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: multiLineChartHeight),
                        kind: .multiLineChart(chart)
                    ))
                    y += multiLineChartHeight + chartAfter
                case .bilateralBars(let items):
                    guard !items.isEmpty else { continue }
                    for (itemIdx, item) in items.enumerated() {
                        try ensureSpace(bilateralRowHeight)
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(x: content.x, y: y, width: content.width, height: bilateralRowHeight),
                            kind: .bilateralItem(item)
                        ))
                        y += bilateralRowHeight + (itemIdx + 1 < items.count ? bilateralRowGap : bilateralAfter)
                    }
                case .imageGrid(let items, let columns, let maxHeight):
                    guard !items.isEmpty else { continue }
                    let cols = max(1, min(3, columns))
                    var cursor = 0
                    while cursor < items.count {
                        let slice = Array(items[cursor..<min(cursor + cols, items.count)])
                        let rowH = imageRowHeight(for: slice, columns: cols, maxHeight: maxHeight)
                        try ensureSpace(rowH)
                        currentVisuals.append(ReportVisualItem(
                            rect: ReportRect(x: content.x, y: y, width: content.width, height: rowH),
                            kind: .imageRow(slice, columns: cols)
                        ))
                        cursor += cols
                        y += rowH + (cursor < items.count ? imageGridGap : imageGridAfter)
                    }
                case .callout(let callout):
                    guard !callout.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    let height = calloutHeight(for: callout)
                    try ensureSpace(height)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: height),
                        kind: .callout(callout)
                    ))
                    y += height + (callout.compact ? 4 : calloutAfter)
                case .podium(let items):
                    guard !items.isEmpty else { continue }
                    let clamped = Array(items.prefix(3))
                    try ensureSpace(podiumHeight)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: podiumHeight),
                        kind: .podium(clamped)
                    ))
                    y += podiumHeight + podiumAfter
                case .signature(let sig):
                    let h = signatureHeight(for: sig)
                    try ensureSpace(h)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: h),
                        kind: .signature(sig)
                    ))
                    y += h + signatureAfter
                case .divider:
                    try ensureSpace(dividerHeight)
                    currentVisuals.append(ReportVisualItem(
                        rect: ReportRect(x: content.x, y: y, width: content.width, height: dividerHeight),
                        kind: .divider
                    ))
                    y += dividerHeight
                case .pageBreak:
                    if !atTop() {
                        try startNewPage()
                    }
                case .keepTogether(let inner):
                    guard !inner.isEmpty else { continue }
                    let leadHeadingPad: Double = {
                        guard !atTop(), case .heading = inner.first else { return 0 }
                        return Self.headingBefore
                    }()
                    if let neededHeight = probeSinglePageHeight(inner, width: content.width),
                       neededHeight + leadHeadingPad <= content.height + 0.001,
                       y + neededHeight + leadHeadingPad > bottom + 0.001,
                       !atTop() {
                        try startNewPage()
                    }
                    try emitBlocks(inner)
                case .columns(let left, let right, let split, let gap):
                    let clamped = min(0.75, max(0.25, split.isFinite ? split : 0.52))
                    let safeGap = max(4, gap.isFinite ? gap : 12)
                    let leftW = (content.width - safeGap) * clamped
                    let rightW = content.width - safeGap - leftW
                    if leftW >= 80, rightW >= 80,
                       let leftSize = try? ReportPageSize(width: leftW + margins.left + margins.right, height: pageSize.height),
                       let rightSize = try? ReportPageSize(width: rightW + margins.left + margins.right, height: pageSize.height),
                       let leftProbe = try? paginate(
                           ReportDocument(title: document.title, subtitle: document.subtitle, blocks: left),
                           pageSize: leftSize, margins: margins, limits: ReportLimits(maxPages: 2), measure: measure
                       ),
                       let rightProbe = try? paginate(
                           ReportDocument(title: document.title, subtitle: document.subtitle, blocks: right),
                           pageSize: rightSize, margins: margins, limits: ReportLimits(maxPages: 2), measure: measure
                       ),
                       leftProbe.pages.count == 1, rightProbe.pages.count == 1 {
                        let lp = leftProbe.pages[0]
                        let rp = rightProbe.pages[0]
                        let lh = max(
                            (lp.items.map(\.rect.maxY).max() ?? leftProbe.contentRect.y) - leftProbe.contentRect.y,
                            (lp.visuals.map(\.rect.maxY).max() ?? leftProbe.contentRect.y) - leftProbe.contentRect.y
                        )
                        let rh = max(
                            (rp.items.map(\.rect.maxY).max() ?? rightProbe.contentRect.y) - rightProbe.contentRect.y,
                            (rp.visuals.map(\.rect.maxY).max() ?? rightProbe.contentRect.y) - rightProbe.contentRect.y
                        )
                        let blockH = max(0, max(lh, rh))
                        if y + blockH > bottom + 0.001, !atTop() {
                            try startNewPage()
                        }
                        let rightOffsetX = leftW + safeGap
                        let dyL = y - leftProbe.contentRect.y
                        let dyR = y - rightProbe.contentRect.y
                        for item in lp.items {
                            current.append(ReportDrawItem(
                                text: item.text,
                                rect: ReportRect(x: item.rect.x, y: item.rect.y + dyL, width: item.rect.width, height: item.rect.height),
                                style: item.style, alignment: item.alignment, tone: item.tone, isBadge: item.isBadge, isBold: item.isBold
                            ))
                        }
                        for vis in lp.visuals {
                            currentVisuals.append(ReportVisualItem(
                                rect: ReportRect(x: vis.rect.x, y: vis.rect.y + dyL, width: vis.rect.width, height: vis.rect.height),
                                kind: vis.kind
                            ))
                        }
                        for item in rp.items {
                            current.append(ReportDrawItem(
                                text: item.text,
                                rect: ReportRect(x: item.rect.x + rightOffsetX, y: item.rect.y + dyR, width: item.rect.width, height: item.rect.height),
                                style: item.style, alignment: item.alignment, tone: item.tone, isBadge: item.isBadge, isBold: item.isBold
                            ))
                        }
                        for vis in rp.visuals {
                            currentVisuals.append(ReportVisualItem(
                                rect: ReportRect(x: vis.rect.x + rightOffsetX, y: vis.rect.y + dyR, width: vis.rect.width, height: vis.rect.height),
                                kind: vis.kind
                            ))
                        }
                        y += blockH + columnsAfter
                    } else {
                        try emitBlocks(left)
                        try emitBlocks(right)
                    }
                }
            }
        }

        try emitBlocks(document.blocks)

        if !current.isEmpty || !currentVisuals.isEmpty || pages.isEmpty {
            pages.append(ReportPage(items: current, visuals: currentVisuals))
        }
        return ReportLayout(pages: pages, pageSize: pageSize, margins: margins)
    }

    private static func columnWidths(contentWidth: Double, weights: [Double]) -> [Double] {
        let safe = weights.map { $0.isFinite && $0 > 0 ? $0 : 1 }
        let total = safe.reduce(0, +)
        guard total > 0 else { return [] }
        return safe.map { contentWidth * ($0 / total) }
    }

    private static func largestPrefix(
        of text: String,
        style: ReportTextStyle,
        width: Double,
        maxHeight: Double,
        measure: ReportTextMeasurer
    ) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if measure(trimmed, style, width) <= maxHeight { return trimmed }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if words.count > 1 {
            var low = 1
            var high = words.count
            var best = 0
            while low <= high {
                let mid = (low + high) / 2
                let candidate = words.prefix(mid).joined(separator: " ")
                if measure(candidate, style, width) <= maxHeight {
                    best = mid
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            if best > 0 {
                return words.prefix(best).joined(separator: " ")
            }
        }
        let chars = Array(trimmed)
        var low = 1
        var high = chars.count
        var best = 0
        while low <= high {
            let mid = (low + high) / 2
            let candidate = String(chars.prefix(mid))
            if measure(candidate, style, width) <= maxHeight {
                best = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best > 0 ? String(chars.prefix(best)) : ""
    }
}
