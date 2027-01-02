import Foundation

/// Axis-aligned rectangle in share-card pixel coordinates.
public struct EncoderShareRect: Equatable, Sendable {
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

    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

/// Pure, deterministic geometry for the Encoder PNG share card across
/// `1:1` (1080×1080), `4:5` (1080×1350), and `9:16` (1080×1920) formats.
/// Keeps every block horizontally centered at `width / 2` and the entire
/// content stack vertically balanced between the header and footer bands.
public struct EncoderShareCardMetrics: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let margin: Double
    public let contentWidth: Double
    public let topBarHeight: Double
    public let brandCenterY: Double
    public let titleCenterY: Double
    public let subtitleCenterY: Double
    public let contentBandTop: Double
    public let contentBandBottom: Double
    public let heroRect: EncoderShareRect
    public let kpiRects: [EncoderShareRect]
    public let chartRect: EncoderShareRect?
    public let chartHeaderCenterY: Double
    public let chartPlotTopY: Double
    public let chartBaselineY: Double
    public let barRects: [EncoderShareRect]
    public let barSlotWidth: Double
    public let showBarValues: Bool
    public let footerDividerY: Double
    public let footerBrandCenterY: Double
}

public enum EncoderShareCardLayout {
    public static func compute(
        width: Double,
        height: Double,
        kpiCount: Int,
        repValues: [Double],
        maxVisibleBars: Int = 12
    ) -> EncoderShareCardMetrics {
        let safeW = max(width, 1)
        let safeH = max(height, 1)
        let margin = safeW * 0.075
        let contentWidth = max(safeW - margin * 2.0, 1)
        let safeKpiCount = min(max(kpiCount, 0), 4)
        let clampedMaxBars = max(maxVisibleBars, 1)
        let shownBars = Array(repValues.prefix(clampedMaxBars))
        let hasChart = !shownBars.isEmpty

        let topBarHeight = safeH * 0.010
        let brandCenterY: Double
        let titleCenterY: Double
        let subtitleCenterY: Double
        let contentBandTop: Double
        let footerDividerY: Double
        let footerBrandCenterY: Double

        let baseHeroH: Double
        let baseTileH: Double
        let baseTile2x2H: Double
        let baseChartH: Double
        let baseBlockGap: Double
        let tileGap: Double

        if safeH <= 1150 {
            // 1:1 square
            brandCenterY = safeH * 0.068
            titleCenterY = safeH * 0.132
            subtitleCenterY = safeH * 0.178
            contentBandTop = safeH * 0.215
            footerDividerY = safeH * 0.905
            footerBrandCenterY = safeH * 0.950
            baseHeroH = 200
            baseTileH = 114
            baseTile2x2H = 100
            baseChartH = 330
            baseBlockGap = 22
            tileGap = 18
        } else if safeH < 1700 {
            // 4:5 portrait post
            brandCenterY = safeH * 0.064
            titleCenterY = safeH * 0.125
            subtitleCenterY = safeH * 0.165
            contentBandTop = safeH * 0.205
            footerDividerY = safeH * 0.905
            footerBrandCenterY = safeH * 0.948
            baseHeroH = 240
            baseTileH = 134
            baseTile2x2H = 118
            baseChartH = 380
            baseBlockGap = 28
            tileGap = 20
        } else {
            // 9:16 story
            brandCenterY = safeH * 0.068
            titleCenterY = safeH * 0.122
            subtitleCenterY = safeH * 0.156
            contentBandTop = safeH * 0.200
            footerDividerY = safeH * 0.910
            footerBrandCenterY = safeH * 0.948
            baseHeroH = 300
            baseTileH = 168
            baseTile2x2H = 154
            baseChartH = 500
            baseBlockGap = 38
            tileGap = 24
        }

        let contentBandBottom = footerDividerY - safeH * 0.024
        let availableBandH = max(contentBandBottom - contentBandTop, 1)

        // Compute KPI grid row count and raw height.
        let kpiRows: Int
        let rawKpiH: Double
        let rawTileH: Double
        switch safeKpiCount {
        case 0:
            kpiRows = 0
            rawTileH = 0
            rawKpiH = 0
        case 1, 2, 3:
            kpiRows = 1
            rawTileH = baseTileH
            rawKpiH = rawTileH
        default:
            kpiRows = 2
            rawTileH = baseTile2x2H
            rawKpiH = rawTileH * 2.0 + tileGap
        }

        let rawChartH = hasChart ? baseChartH : 0
        let blockCount = 1 + (safeKpiCount > 0 ? 1 : 0) + (hasChart ? 1 : 0)
        let rawGaps = Double(max(blockCount - 1, 0)) * baseBlockGap
        let rawTotalH = baseHeroH + rawKpiH + rawChartH + rawGaps

        // Automatically scale heights down if the stack exceeds the available band.
        let scale = rawTotalH > availableBandH ? max(availableBandH / rawTotalH, 0.25) : 1.0
        let heroH = baseHeroH * scale
        let tileH = rawTileH * scale
        let rowGap = tileGap * scale
        let kpiH = kpiRows == 0 ? 0 : (Double(kpiRows) * tileH + Double(kpiRows - 1) * rowGap)
        let chartH = rawChartH * scale
        let blockGap = baseBlockGap * scale
        let totalH = heroH + kpiH + chartH + Double(max(blockCount - 1, 0)) * blockGap

        let startY = contentBandTop + max((availableBandH - totalH) * 0.5, 0)
        var cursorY = startY

        let heroRect = EncoderShareRect(x: margin, y: cursorY, width: contentWidth, height: heroH)
        cursorY += heroH + blockGap

        // KPI grid: 1–3 tiles in one symmetric row, 4 tiles in a 2×2 grid.
        var kpiRects: [EncoderShareRect] = []
        if safeKpiCount > 0 {
            let cols = safeKpiCount == 4 ? 2 : safeKpiCount
            let tileW = max((contentWidth - tileGap * Double(cols - 1)) / Double(cols), 1)
            for row in 0..<kpiRows {
                let rowY = cursorY + Double(row) * (tileH + rowGap)
                for col in 0..<cols {
                    let tileX = margin + Double(col) * (tileW + tileGap)
                    kpiRects.append(EncoderShareRect(x: tileX, y: rowY, width: tileW, height: tileH))
                }
            }
            cursorY += kpiH + blockGap
        }

        // Repetition bar chart block (centered horizontal bar group).
        let chartRect: EncoderShareRect?
        let chartHeaderCenterY: Double
        let chartPlotTopY: Double
        let chartBaselineY: Double
        let barRects: [EncoderShareRect]
        let barSlotWidth: Double
        let showBarValues = shownBars.count <= 10

        if hasChart {
            let cRect = EncoderShareRect(x: margin, y: cursorY, width: contentWidth, height: chartH)
            chartRect = cRect
            chartHeaderCenterY = cRect.y + cRect.height * 0.115
            let headerClearance = cRect.height * (showBarValues ? 0.28 : 0.22)
            let bottomPadding = cRect.height * 0.145
            chartPlotTopY = cRect.y + headerClearance
            chartBaselineY = cRect.maxY - bottomPadding
            let maxBarH = max(chartBaselineY - chartPlotTopY, 1)

            let innerPadX = cRect.width * 0.055
            let usableW = max(cRect.width - innerPadX * 2.0, 1)
            let count = shownBars.count
            let slotW = min(usableW / Double(count), 124.0)
            let groupW = slotW * Double(count)
            let groupStartX = cRect.midX - groupW * 0.5
            let barW = min(slotW * 0.58, 60.0)
            let maxValue = max(shownBars.filter { $0.isFinite && $0 > 0 }.max() ?? 1.0, 1e-6)

            barSlotWidth = slotW
            var builtBars: [EncoderShareRect] = []
            for (index, rawVal) in shownBars.enumerated() {
                let sanitized = rawVal.isFinite && rawVal > 0 ? rawVal : 0
                let frac = min(max(sanitized / maxValue, 0), 1)
                let h = min(max(frac * maxBarH, 8.0), maxBarH)
                let x = groupStartX + Double(index) * slotW + (slotW - barW) * 0.5
                builtBars.append(EncoderShareRect(x: x, y: chartBaselineY - h, width: barW, height: h))
            }
            barRects = builtBars
        } else {
            chartRect = nil
            chartHeaderCenterY = 0
            chartPlotTopY = 0
            chartBaselineY = 0
            barRects = []
            barSlotWidth = 0
        }

        return EncoderShareCardMetrics(
            width: safeW,
            height: safeH,
            margin: margin,
            contentWidth: contentWidth,
            topBarHeight: topBarHeight,
            brandCenterY: brandCenterY,
            titleCenterY: titleCenterY,
            subtitleCenterY: subtitleCenterY,
            contentBandTop: contentBandTop,
            contentBandBottom: contentBandBottom,
            heroRect: heroRect,
            kpiRects: kpiRects,
            chartRect: chartRect,
            chartHeaderCenterY: chartHeaderCenterY,
            chartPlotTopY: chartPlotTopY,
            chartBaselineY: chartBaselineY,
            barRects: barRects,
            barSlotWidth: barSlotWidth,
            showBarValues: showBarValues,
            footerDividerY: footerDividerY,
            footerBrandCenterY: footerBrandCenterY
        )
    }
}
