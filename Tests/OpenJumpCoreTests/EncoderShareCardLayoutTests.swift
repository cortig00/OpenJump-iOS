import XCTest
@testable import OpenJumpCore

final class EncoderShareCardLayoutTests: XCTestCase {
    private let formats: [(name: String, width: Double, height: Double)] = [
        ("1x1", 1080, 1080),
        ("4x5", 1080, 1350),
        ("9x16", 1080, 1920),
    ]

    func testAllBlocksAndBarsAreHorizontallyCenteredAcrossFormatsAndCounts() {
        let repCounts = [0, 1, 3, 8, 12, 20]
        let kpiCounts = [0, 1, 2, 3, 4]

        for fmt in formats {
            let centerX = fmt.width * 0.5
            for kpis in kpiCounts {
                for reps in repCounts {
                    let values = (0..<reps).map { max(0.3, 1.0 - Double($0) * 0.03) }
                    let m = EncoderShareCardLayout.compute(
                        width: fmt.width,
                        height: fmt.height,
                        kpiCount: kpis,
                        repValues: values
                    )

                    XCTAssertEqual(m.heroRect.midX, centerX, accuracy: 1e-6, "\(fmt.name) kpi=\(kpis) reps=\(reps) hero center")

                    XCTAssertEqual(m.kpiRects.count, kpis, "\(fmt.name) kpi=\(kpis) count")
                    if !m.kpiRects.isEmpty {
                        let minX = m.kpiRects.map(\.x).min()!
                        let maxX = m.kpiRects.map(\.maxX).max()!
                        XCTAssertEqual((minX + maxX) * 0.5, centerX, accuracy: 1e-6, "\(fmt.name) kpi=\(kpis) reps=\(reps) kpi grid center")
                        if kpis == 4 {
                            XCTAssertEqual(m.kpiRects[0].width, m.kpiRects[1].width, accuracy: 1e-6)
                            XCTAssertEqual(m.kpiRects[0].y, m.kpiRects[1].y, accuracy: 1e-6)
                            XCTAssertEqual(m.kpiRects[2].y, m.kpiRects[3].y, accuracy: 1e-6)
                            XCTAssertGreaterThan(m.kpiRects[2].y, m.kpiRects[0].maxY)
                        }
                    }

                    if reps == 0 {
                        XCTAssertNil(m.chartRect, "\(fmt.name) kpi=\(kpis) no chart")
                        XCTAssertTrue(m.barRects.isEmpty)
                    } else {
                        let chart = try! XCTUnwrap(m.chartRect)
                        XCTAssertEqual(chart.midX, centerX, accuracy: 1e-6, "\(fmt.name) kpi=\(kpis) reps=\(reps) chart center")
                        XCTAssertEqual(m.barRects.count, min(reps, 12))
                        let barMinX = m.barRects.map(\.x).min()!
                        let barMaxX = m.barRects.map(\.maxX).max()!
                        XCTAssertEqual((barMinX + barMaxX) * 0.5, centerX, accuracy: 1e-6, "\(fmt.name) kpi=\(kpis) reps=\(reps) bar group center")
                        for bar in m.barRects {
                            XCTAssertGreaterThanOrEqual(bar.x, chart.x - 1e-6)
                            XCTAssertLessThanOrEqual(bar.maxX, chart.maxX + 1e-6)
                            XCTAssertGreaterThanOrEqual(bar.y, m.chartPlotTopY - 1e-6)
                            XCTAssertEqual(bar.maxY, m.chartBaselineY, accuracy: 1e-6)
                        }
                    }
                }
            }
        }
    }

    func testBlocksStayInsideContentBandWithoutOverlap() {
        for fmt in formats {
            for kpis in [0, 1, 2, 3, 4] {
                for reps in [0, 1, 5, 12] {
                    let values = (0..<reps).map { 0.8 - Double($0) * 0.02 }
                    let m = EncoderShareCardLayout.compute(
                        width: fmt.width,
                        height: fmt.height,
                        kpiCount: kpis,
                        repValues: values
                    )

                    XCTAssertGreaterThanOrEqual(m.heroRect.y, m.contentBandTop - 1e-6)
                    XCTAssertLessThanOrEqual(m.heroRect.maxY, m.footerDividerY + 1e-6)

                    var prevMaxY = m.heroRect.maxY
                    if !m.kpiRects.isEmpty {
                        let kpiMinY = m.kpiRects.map(\.y).min()!
                        let kpiMaxY = m.kpiRects.map(\.maxY).max()!
                        XCTAssertGreaterThan(kpiMinY, prevMaxY, "\(fmt.name) kpi overlaps hero")
                        XCTAssertLessThanOrEqual(kpiMaxY, m.footerDividerY + 1e-6)
                        prevMaxY = kpiMaxY
                    }

                    if let chart = m.chartRect {
                        XCTAssertGreaterThan(chart.y, prevMaxY, "\(fmt.name) chart overlaps previous block")
                        XCTAssertLessThanOrEqual(chart.maxY, m.footerDividerY + 1e-6)
                    }
                }
            }
        }
    }

    func testSingleAndFewBarsStayCenteredInsteadOfStretching() {
        let m1 = EncoderShareCardLayout.compute(width: 1080, height: 1350, kpiCount: 3, repValues: [0.82])
        XCTAssertEqual(m1.barRects.count, 1)
        XCTAssertEqual(m1.barRects[0].midX, 540, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(m1.barRects[0].width, 60.0 + 1e-6)
        XCTAssertTrue(m1.showBarValues)

        let m12 = EncoderShareCardLayout.compute(
            width: 1080, height: 1350, kpiCount: 3,
            repValues: Array(repeating: 0.75, count: 12)
        )
        XCTAssertEqual(m12.barRects.count, 12)
        XCTAssertFalse(m12.showBarValues)
    }

    func testVerticalCenteringBalancesFreeSpace() {
        let m = EncoderShareCardLayout.compute(width: 1080, height: 1350, kpiCount: 3, repValues: [])
        let topPad = m.heroRect.y - m.contentBandTop
        let bottomY = m.kpiRects.map(\.maxY).max()!
        let bottomPad = m.contentBandBottom - bottomY
        XCTAssertEqual(topPad, bottomPad, accuracy: 1e-6)
    }
}
