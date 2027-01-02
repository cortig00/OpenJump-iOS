import XCTest
@testable import OpenJumpCore

final class ReportPaginatorTests: XCTestCase {
    private func stubMeasure(text: String, style: ReportTextStyle, width: Double) -> Double {
        let charWidth: Double
        let lineHeight: Double
        switch style {
        case .title: charWidth = 8; lineHeight = 24
        case .subtitle: charWidth = 6; lineHeight = 16
        case .heading: charWidth = 7; lineHeight = 18
        case .key, .tableHeader: charWidth = 6; lineHeight = 14
        case .caption, .note, .tableCell: charWidth = 5.5; lineHeight = 12
        case .body, .value: charWidth = 5.5; lineHeight = 12
        }
        let charsPerLine = max(1, Int(width / charWidth))
        let lines = max(1, Int(ceil(Double(text.count) / Double(charsPerLine))))
        return Double(lines) * lineHeight
    }

    private func assertInsideContent(_ layout: ReportLayout, file: StaticString = #filePath, line: UInt = #line) {
        let content = layout.contentRect
        for (pageIndex, page) in layout.pages.enumerated() {
            for item in page.items {
                XCTAssertGreaterThanOrEqual(item.rect.x, content.x - 0.001, "page \(pageIndex) x", file: file, line: line)
                XCTAssertGreaterThanOrEqual(item.rect.y, content.y - 0.001, "page \(pageIndex) y: \(item.text.prefix(20))", file: file, line: line)
                XCTAssertLessThanOrEqual(item.rect.maxX, content.maxX + 0.001, "page \(pageIndex) maxX", file: file, line: line)
                XCTAssertLessThanOrEqual(item.rect.maxY, content.maxY + 0.001, "page \(pageIndex) maxY: \(item.text.prefix(20))", file: file, line: line)
                XCTAssertGreaterThan(item.rect.height, 0, "page \(pageIndex) height", file: file, line: line)
                XCTAssertGreaterThan(item.rect.width, 0, "page \(pageIndex) width", file: file, line: line)
                // Drawn height must cover the measured text at the drawn width.
                XCTAssertLessThanOrEqual(
                    stubMeasure(text: item.text, style: item.style, width: item.rect.width),
                    item.rect.height + 0.001,
                    "page \(pageIndex) measured text taller than item rect: \(item.text.prefix(24))",
                    file: file, line: line
                )
            }
            if pageIndex < layout.pages.count - 1, let lastItem = page.items.last, lastItem.style == .heading {
                let hasFollowingVisual = page.visuals.contains { $0.rect.y >= lastItem.rect.y }
                XCTAssertTrue(
                    hasFollowingVisual,
                    "page \(pageIndex) ends with an orphan heading",
                    file: file, line: line
                )
            }
        }
    }

    func testEmptyDocumentProducesOneBlankPage() throws {
        let doc = ReportDocument(title: "Empty", blocks: [])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(layout.pages.count, 1)
        XCTAssertTrue(layout.pages[0].items.isEmpty)
        XCTAssertEqual(layout.pageSize, .a4)
        XCTAssertEqual(layout.margins, .standard)
    }

    func testBasicDocumentStaysInsideContentAndIsDeterministic() throws {
        let doc = ReportDocument(
            title: "Athlete report",
            subtitle: "Generated 24/12/2026",
            blocks: [
                .title("Athlete report"),
                .subtitle("Generated 24/12/2026"),
                .heading("Profile"),
                .keyValues([
                    ReportKeyValue(key: "Name", value: "Ana"),
                    ReportKeyValue(key: "Body mass", value: "70 kg"),
                    ReportKeyValue(key: "Notes", value: String(repeating: "long note ", count: 30)),
                ]),
                .paragraph("A short summary paragraph."),
                .note("Only equivalent measurements should be compared."),
                .table(
                    headers: ["Date", "Protocol", "Result"],
                    rows: [
                        ["24/12", "CMJ", "32.4 cm"],
                        ["23/12", "SJ", "30.1 cm"],
                    ],
                    columnWeights: [1, 1, 1.4]
                ),
            ]
        )
        let first = try ReportPaginator.paginate(doc, measure: stubMeasure)
        let second = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(first, second)
        assertInsideContent(first)
        let styles = first.pages.flatMap(\.items).map(\.style)
        XCTAssertTrue(styles.contains(.title))
        XCTAssertTrue(styles.contains(.subtitle))
        XCTAssertTrue(styles.contains(.heading))
        XCTAssertTrue(styles.contains(.key))
        XCTAssertTrue(styles.contains(.value))
        XCTAssertTrue(styles.contains(.body))
        XCTAssertTrue(styles.contains(.note))
        XCTAssertTrue(styles.contains(.tableHeader))
        XCTAssertTrue(styles.contains(.tableCell))
    }

    func testLongParagraphsSplitAcrossPagesWithoutLosingWords() throws {
        let words = (0..<900).map { "word\($0)" }
        let text = words.joined(separator: " ")
        let doc = ReportDocument(title: "Long", blocks: [
            .title("Long"),
            .paragraph(text),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertGreaterThan(layout.pages.count, 1)
        assertInsideContent(layout)
        let bodyText = layout.pages.flatMap(\.items).filter { $0.style == .body }.map(\.text).joined(separator: " ")
        XCTAssertEqual(bodyText.split(whereSeparator: { $0.isWhitespace }).map(String.init), words)
    }

    func testOverlongSingleTokenProgressesAndSplits() throws {
        let token = String(repeating: "x", count: 8_000)
        let doc = ReportDocument(title: "Token", blocks: [
            .paragraph(token),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertGreaterThan(layout.pages.count, 1)
        assertInsideContent(layout)
        let joined = layout.pages.flatMap(\.items).filter { $0.style == .body }.map(\.text).joined()
        XCTAssertEqual(joined, token)
    }

    func testTableHeaderRepeatsOnEveryPage() throws {
        let rows = (0..<80).map { ["Row \($0)", "Protocol \($0 % 3)", "Value \($0)"] }
        let doc = ReportDocument(title: "Table", blocks: [
            .table(headers: ["Name", "Protocol", "Value"], rows: rows, columnWeights: [1, 1, 1]),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertGreaterThan(layout.pages.count, 1)
        assertInsideContent(layout)
        for (index, page) in layout.pages.enumerated() {
            XCTAssertEqual(page.items.first?.style, .tableHeader, "page \(index) must start with a repeated header")
            XCTAssertEqual(page.items.first?.text, "Name")
        }
        let body = layout.pages.flatMap(\.items).filter { $0.style == .tableCell }.map(\.text)
        XCTAssertEqual(body.count, rows.count * 3)
    }

    func testHeadingStaysWithFollowingParagraph() throws {
        let doc = ReportDocument(title: "Keep", blocks: [
            .title("Keep"),
            .spacer(670),
            .heading("Heading"),
            .paragraph("Following body text."),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(layout.pages.count, 2)
        assertInsideContent(layout)
        XCTAssertFalse(layout.pages[0].items.contains { $0.style == .heading })
        XCTAssertTrue(layout.pages[1].items.contains { $0.style == .heading })
        XCTAssertTrue(layout.pages[1].items.contains { $0.style == .body })
    }

    func testPageCapFailsClosed() throws {
        let words = (0..<900).map { "word\($0)" }.joined(separator: " ")
        let doc = ReportDocument(title: "Long", blocks: [.paragraph(words)])
        do {
            _ = try ReportPaginator.paginate(doc, limits: ReportLimits(maxPages: 1), measure: stubMeasure)
            XCTFail("expected tooLarge")
        } catch {
            XCTAssertEqual(error as? ReportError, .tooLarge)
        }
    }

    func testKeyValueRowsAndTableWithoutRows() throws {
        let doc = ReportDocument(title: "Meta", blocks: [
            .keyValues([ReportKeyValue(key: "A", value: "One")]),
            .table(headers: ["Col1", "Col2"], rows: [], columnWeights: [1, 1]),
            .spacer(5),
            .paragraph("End"),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        assertInsideContent(layout)
        XCTAssertTrue(layout.pages.flatMap(\.items).contains { $0.style == .key })
        XCTAssertTrue(layout.pages.flatMap(\.items).contains { $0.style == .tableHeader })
        XCTAssertTrue(layout.pages.flatMap(\.items).contains { $0.text == "End" })
    }

    func testHeadingStaysWithKeyValuesNoteAndTable() throws {
        // Exact-fit and one-point-over boundaries for each non-paragraph
        // following block, computed from the stub's font metrics.
        let fits: [(spacer: Double, next: ReportBlock, nextStyle: ReportTextStyle, nextText: String)] = [
            (650, .keyValues([ReportKeyValue(key: "A", value: "One")]), .key, "A"),
            (660, .note("N"), .note, "N"),
            (635, .table(headers: ["H"], rows: [["R"]], columnWeights: [1]), .tableHeader, "H"),
        ]
        let moves: [(spacer: Double, next: ReportBlock, nextStyle: ReportTextStyle, nextText: String)] = [
            (660, .keyValues([ReportKeyValue(key: "A", value: "One")]), .key, "A"),
            (665, .note("N"), .note, "N"),
            (645, .table(headers: ["H"], rows: [["R"]], columnWeights: [1]), .tableHeader, "H"),
        ]
        for probe in fits {
            let doc = ReportDocument(title: "K", blocks: [
                .title("K"), .spacer(probe.spacer), .heading("Heading"), probe.next,
            ])
            let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
            XCTAssertEqual(layout.pages.count, 1, "probe \(probe.nextStyle) should fit with heading")
            assertInsideContent(layout)
            XCTAssertTrue(layout.pages[0].items.contains { $0.style == .heading })
            XCTAssertTrue(layout.pages[0].items.contains { $0.style == probe.nextStyle && $0.text == probe.nextText })
        }
        for probe in moves {
            let doc = ReportDocument(title: "K", blocks: [
                .title("K"), .spacer(probe.spacer), .heading("Heading"), probe.next,
            ])
            let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
            XCTAssertEqual(layout.pages.count, 2, "probe \(probe.nextStyle) must move heading to page 2")
            assertInsideContent(layout)
            XCTAssertFalse(layout.pages[0].items.contains { $0.style == .heading })
            XCTAssertTrue(layout.pages[1].items.contains { $0.style == .heading })
            XCTAssertTrue(layout.pages[1].items.contains { $0.style == probe.nextStyle && $0.text == probe.nextText })
        }
    }

    func testSpacerNeverThrowsOrEmitsTrailingBlankPage() throws {
        let trailing = ReportDocument(title: "S", blocks: [.title("S"), .spacer(1000)])
        let trailingLayout = try ReportPaginator.paginate(trailing, measure: stubMeasure)
        XCTAssertEqual(trailingLayout.pages.count, 1)
        XCTAssertFalse(trailingLayout.pages[0].items.isEmpty)

        let only = ReportDocument(title: "S", blocks: [.spacer(1000)])
        let onlyLayout = try ReportPaginator.paginate(only, measure: stubMeasure)
        XCTAssertEqual(onlyLayout.pages.count, 1)
        XCTAssertTrue(onlyLayout.pages[0].items.isEmpty)

        // A trailing spacer must not consume the page cap.
        _ = try ReportPaginator.paginate(
            trailing, limits: ReportLimits(maxPages: 1), measure: stubMeasure
        )

        let followed = ReportDocument(title: "S", blocks: [.title("S"), .spacer(1000), .paragraph("End")])
        let followedLayout = try ReportPaginator.paginate(followed, measure: stubMeasure)
        XCTAssertEqual(followedLayout.pages.count, 2)
        assertInsideContent(followedLayout)
        XCTAssertEqual(followedLayout.pages[1].items.last?.text, "End")
    }

    func testMalformedTablesFailClosedAndEmptyWeightsDefault() throws {
        let badHeaders = ReportDocument(title: "T", blocks: [
            .table(headers: [], rows: [["orphan"]], columnWeights: []),
        ])
        do {
            _ = try ReportPaginator.paginate(badHeaders, measure: stubMeasure)
            XCTFail("rows without headers must fail closed")
        } catch {
            XCTAssertEqual(error as? ReportError, .invalidSnapshot)
        }
        let badWeights = ReportDocument(title: "T", blocks: [
            .table(headers: ["A", "B"], rows: [["1", "2"]], columnWeights: [1]),
        ])
        do {
            _ = try ReportPaginator.paginate(badWeights, measure: stubMeasure)
            XCTFail("mismatched weights must fail closed")
        } catch {
            XCTAssertEqual(error as? ReportError, .invalidSnapshot)
        }
        let emptyWeights = ReportDocument(title: "T", blocks: [
            .table(headers: ["A", "B"], rows: [["1", "2"]], columnWeights: []),
        ])
        let layout = try ReportPaginator.paginate(emptyWeights, measure: stubMeasure)
        assertInsideContent(layout)
        let cells = layout.pages.flatMap(\.items).filter { $0.style == .tableCell }.map(\.text)
        XCTAssertEqual(cells, ["1", "2"])
    }

    func testExactPageAndDocumentPageCapBoundaries() throws {
        let words = (0..<900).map { "word\($0)" }.joined(separator: " ")
        let doc = ReportDocument(title: "Long", blocks: [.title("Long"), .paragraph(words)])
        let unlimited = try ReportPaginator.paginate(doc, limits: ReportLimits(maxPages: 50), measure: stubMeasure)
        XCTAssertGreaterThan(unlimited.pages.count, 1)
        let exact = try ReportPaginator.paginate(
            doc, limits: ReportLimits(maxPages: unlimited.pages.count), measure: stubMeasure
        )
        XCTAssertEqual(exact.pages.count, unlimited.pages.count)
        do {
            _ = try ReportPaginator.paginate(
                doc, limits: ReportLimits(maxPages: unlimited.pages.count - 1), measure: stubMeasure
            )
            XCTFail("one page short must throw tooLarge")
        } catch {
            XCTAssertEqual(error as? ReportError, .tooLarge)
        }
    }

    func testRichVisualBlocksStayInsideContentAndPaginateCleanly() throws {
        let cards = (0..<6).map { ReportMetricCard(label: "KPI \($0)", value: "\($0) cm", detail: "detail", tone: .accent) }
        let bars = (0..<8).map { ReportBarItem(label: "R\($0 + 1)", value: Double($0 + 1) * 0.1, valueText: "0.\($0 + 1)", tone: .positive) }
        let bilateral = (0..<16).map {
            ReportBilateralItem(label: "Test \($0)", leftValue: 30, rightValue: 28, leftText: "30°", rightText: "28°", asymmetryText: "6.7%", tone: .positive)
        }
        let images = (0..<5).map { ReportImageItem(imageID: "img-\($0)", caption: "Frame \($0)", subtitle: "t=0.\($0)s", aspectRatio: 4.0 / 3.0) }
        let doc = ReportDocument(
            title: "Rich Report",
            blocks: [
                .heroBanner(ReportHeroBanner(badge: "ENCODER", title: "Back Squat", subtitle: "Athlete", metadata: ["100 kg", "8 reps"], statusLabel: "OK", statusTone: .positive)),
                .heading("Metrics"),
                .kpiGrid(cards, columns: 3),
                .heading("Velocity"),
                .barChart(ReportBarChart(title: "MCV", subtitle: "m/s", items: bars, referenceValue: 0.5, referenceLabel: "Mean")),
                .heading("Profile"),
                .lineChart(ReportLineChart(
                    title: "F-V", xAxisLabel: "v (m/s)", yAxisLabel: "F (N)",
                    points: [ReportChartPoint(x: 1.0, y: 2000), ReportChartPoint(x: 2.0, y: 1200)],
                    connectPoints: false,
                    segments: [ReportChartSegment(x1: 0, y1: 2800, x2: 3.5, y2: 0, label: "Fit", dashed: false, tone: .accent)]
                )),
                .heading("Bilateral"),
                .bilateralBars(bilateral),
                .heading("Frames"),
                .imageGrid(images, columns: 2, maxHeight: 160),
                .callout(ReportCallout(title: "Note", text: "Check alignment.", tone: .warning)),
            ]
        )
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        assertInsideContent(layout)
        XCTAssertGreaterThan(layout.pages.count, 1)

        let content = layout.contentRect
        for (pageIndex, page) in layout.pages.enumerated() {
            for visual in page.visuals {
                XCTAssertGreaterThanOrEqual(visual.rect.x, content.x - 0.001, "page \(pageIndex) visual x")
                XCTAssertGreaterThanOrEqual(visual.rect.y, content.y - 0.001, "page \(pageIndex) visual y")
                XCTAssertLessThanOrEqual(visual.rect.maxX, content.maxX + 0.001, "page \(pageIndex) visual maxX")
                XCTAssertLessThanOrEqual(visual.rect.maxY, content.maxY + 0.001, "page \(pageIndex) visual maxY")
                XCTAssertGreaterThan(visual.rect.height, 0)
            }
        }
    }

    func testHorizontalBarChartDynamicHeightAndMultiChunkPagination() throws {
        let smallItems = (0..<3).map {
            ReportBarItem(label: "Athlete \($0)", value: Double(30 + $0), valueText: "\(30 + $0) cm", secondaryText: "-2%")
        }
        let largeItems = (0..<16).map {
            ReportBarItem(label: "Athlete \($0)", value: Double(40 - $0), valueText: "\(40 - $0) cm")
        }
        let doc = ReportDocument(title: "Rankings", blocks: [
            .barChart(ReportBarChart(title: "Small", items: smallItems, referenceValue: 31, referenceLabel: "Mean", orientation: .horizontal)),
            .barChart(ReportBarChart(title: "Large", items: largeItems, referenceValue: 30, referenceLabel: "Mean", orientation: .horizontal)),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        assertInsideContent(layout)
        let charts = layout.pages.flatMap(\.visuals).compactMap { vis -> (Double, ReportBarChart)? in
            if case .barChart(let chart) = vis.kind { return (vis.rect.height, chart) }
            return nil
        }
        // Small (3 items) + Large split into 2 chunks (12 + 4 items) = 3 chart visuals.
        XCTAssertEqual(charts.count, 3)
        XCTAssertLessThan(charts[0].0, charts[1].0, "3-item horizontal chart must be shorter than 12-item chunk")
        XCTAssertEqual(charts[1].1.items.count, 12)
        XCTAssertEqual(charts[2].1.items.count, 4)
        XCTAssertEqual(charts[1].1.subtitle, "1/2")
        XCTAssertEqual(charts[2].1.subtitle, "2/2")
    }

    func testRichTableAlignmentsBadgesAndHeaderRepetition() throws {
        let rows: [[ReportTableCell]] = (0..<60).map { i in
            [
                ReportTableCell(text: "\(i + 1)"),
                ReportTableCell(text: "Athlete \(i)", isBold: true),
                ReportTableCell(text: "42.\(i % 10) cm"),
                ReportTableCell(text: i.isMultiple(of: 2) ? "OK" : "Alert", tone: i.isMultiple(of: 2) ? .positive : .warning, isBadge: true),
            ]
        }
        let rich = ReportRichTable(
            headers: ["#", "Name", "CMJ", "Status"],
            rows: rows,
            columnWeights: [0.4, 1.8, 1.0, 1.0],
            alignments: [.trailing, .leading, .trailing, .center]
        )
        let layout = try ReportPaginator.paginate(ReportDocument(title: "RichTable", blocks: [.richTable(rich)]), measure: stubMeasure)
        XCTAssertGreaterThan(layout.pages.count, 1)
        assertInsideContent(layout)
        for page in layout.pages {
            XCTAssertEqual(page.items.first?.style, .tableHeader)
            XCTAssertEqual(page.items.first?.alignment, .trailing)
        }
        let badges = layout.pages.flatMap(\.items).filter(\.isBadge)
        XCTAssertEqual(badges.count, 60)
    }

    func testMultiLineChartPodiumSignatureAndDividerStayInBounds() throws {
        let series = [
            ReportLineSeries(name: "Ana", points: [ReportChartPoint(x: 0, y: 30), ReportChartPoint(x: 1, y: 33)], colorIndex: 0),
            ReportLineSeries(name: "Luis", points: [ReportChartPoint(x: 0, y: 38), ReportChartPoint(x: 1, y: 40)], colorIndex: 1, dashed: true),
        ]
        let doc = ReportDocument(title: "Coach Pack", blocks: [
            .podium([
                ReportPodiumItem(rank: 1, name: "Luis", valueText: "40 cm", detail: "PR", tone: .positive),
                ReportPodiumItem(rank: 2, name: "Ana", valueText: "33 cm", detail: "-17.5%", tone: .accent),
            ]),
            .multiLineChart(ReportMultiLineChart(
                title: "Trend", xAxisLabel: "Date", yAxisLabel: "cm",
                xTickLabels: ["1 Dic", "15 Dic"], series: series, referenceValue: 35, referenceLabel: "Avg"
            )),
            .divider,
            .signature(ReportSignatureBlock(
                notesTitle: "Notes",
                notes: "Keep focusing on eccentric stiffness.",
                signedBy: "Coach",
                organization: "Club",
                dateText: "29 Dic 2026"
            )),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        assertInsideContent(layout)
        let content = layout.contentRect
        for visual in layout.pages.flatMap(\.visuals) {
            XCTAssertGreaterThanOrEqual(visual.rect.x, content.x - 0.001)
            XCTAssertLessThanOrEqual(visual.rect.maxX, content.maxX + 0.001)
            XCTAssertLessThanOrEqual(visual.rect.maxY, content.maxY + 0.001)
        }
    }

    func testKeepTogetherMovesAsUnitAndFlowsIfOversized() throws {
        let doc = ReportDocument(title: "KeepGroup", blocks: [
            .title("Top"),
            .spacer(640),
            .keepTogether([
                .heading("Section"),
                .paragraph("Line one of the kept block."),
                .paragraph("Line two of the kept block."),
                .callout(ReportCallout(text: "Details inside kept group.", tone: .accent)),
            ]),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(layout.pages.count, 2)
        assertInsideContent(layout)
        XCTAssertFalse(layout.pages[0].items.contains { $0.style == .heading })
        XCTAssertTrue(layout.pages[1].items.contains { $0.style == .heading })
        XCTAssertTrue(layout.pages[1].visuals.contains { if case .callout = $0.kind { return true }; return false })

        // Oversized keepTogether (>1 page) must flow cleanly without throwing tooLarge.
        let huge = (0..<1200).map { "word\($0)" }.joined(separator: " ")
        let oversized = ReportDocument(title: "Huge", blocks: [.keepTogether([.paragraph(huge)])])
        let oversizedLayout = try ReportPaginator.paginate(oversized, limits: ReportLimits(maxPages: 10), measure: stubMeasure)
        XCTAssertGreaterThan(oversizedLayout.pages.count, 1)
        assertInsideContent(oversizedLayout)
    }

    func testTwoColumnLayoutSideBySideAndFallback() throws {
        let doc = ReportDocument(title: "Cols", blocks: [
            .columns(
                left: [.lineChart(ReportLineChart(title: "Trend", xAxisLabel: "d", yAxisLabel: "cm", points: [ReportChartPoint(x: 0, y: 10), ReportChartPoint(x: 1, y: 12)]))],
                right: [.heading("PRs"), .paragraph("CMJ 42 cm")],
                split: 0.55,
                gap: 12
            ),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(layout.pages.count, 1)
        assertInsideContent(layout)
        let chart = layout.pages[0].visuals.first { if case .lineChart = $0.kind { return true }; return false }
        let heading = layout.pages[0].items.first { $0.style == .heading }
        XCTAssertNotNil(chart)
        XCTAssertNotNil(heading)
        XCTAssertGreaterThan(heading!.rect.x, chart!.rect.maxX, "Right column must sit strictly to the right of left column")
    }

    func testPageBreakAndCompactCallout() throws {
        let doc = ReportDocument(title: "PB", blocks: [
            .title("Page 1"),
            .pageBreak,
            .callout(ReportCallout(text: "Compact disclaimer note.", tone: .neutral, compact: true)),
            .pageBreak, // Trailing page break must not emit a blank page.
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(layout.pages.count, 2)
        assertInsideContent(layout)
        let compactCallout = layout.pages[1].visuals.first { if case .callout(let c) = $0.kind { return c.compact }; return false }
        XCTAssertNotNil(compactCallout)
    }

    func testHeroMetricAndPhaseTimelineLayoutInBoundsAndTwoColumn() throws {
        let hero = ReportHeroMetric(
            label: "Height",
            value: "42.5 cm",
            uncertainty: "±0.4 cm",
            subtitle: "0.425 m · 240 fps",
            badges: [
                ReportMetricBadge(text: "PR", tone: .positive),
                ReportMetricBadge(text: "+3.2% vs 30d avg", tone: .positive),
            ],
            tone: .accent,
            compact: false
        )
        let chart = ReportLineChart(
            title: "Trend", subtitle: "cm", xAxisLabel: "Date", yAxisLabel: "cm",
            points: [ReportChartPoint(x: 1, y: 39), ReportChartPoint(x: 2, y: 41), ReportChartPoint(x: 3, y: 42.5, label: "42.5")],
            connectPoints: true,
            xTickLabels: ["1 Dec", "15 Dec", "29 Dec"]
        )
        let timeline = ReportPhaseTimeline(
            title: "Phases",
            subtitle: "Total: 900 ms",
            phases: [
                ReportPhaseSegment(label: "Impulse", durationText: "312 ms", fraction: 0.35, tone: .positive),
                ReportPhaseSegment(label: "Flight", durationText: "588 ms", fraction: 0.65, tone: .accent),
            ],
            markers: [
                ReportPhaseMarker(label: "Start", detailText: "#1 · 0 ms", position: 0),
                ReportPhaseMarker(label: "Takeoff", detailText: "#76 · +312 ms", position: 0.35),
                ReportPhaseMarker(label: "Landing", detailText: "#217 · +900 ms", position: 1),
            ]
        )
        let doc = ReportDocument(title: "Jump", blocks: [
            .columns(left: [.heroMetric(hero)], right: [.lineChart(chart)], split: 0.43, gap: 12),
            .phaseTimeline(timeline),
        ])
        let layout = try ReportPaginator.paginate(doc, measure: stubMeasure)
        XCTAssertEqual(layout.pages.count, 1)
        assertInsideContent(layout)
        let heroVis = layout.pages[0].visuals.first { if case .heroMetric = $0.kind { return true }; return false }
        let lineVis = layout.pages[0].visuals.first { if case .lineChart = $0.kind { return true }; return false }
        let phaseVis = layout.pages[0].visuals.first { if case .phaseTimeline = $0.kind { return true }; return false }
        XCTAssertNotNil(heroVis)
        XCTAssertNotNil(lineVis)
        XCTAssertNotNil(phaseVis)
        XCTAssertGreaterThan(lineVis!.rect.x, heroVis!.rect.maxX)
        XCTAssertEqual(heroVis!.rect.height, lineVis!.rect.height, accuracy: 0.01)
    }

    func testReportVisualStyleIncludesBrandAndRoundTripsCodable() throws {
        XCTAssertEqual(ReportVisualStyle.allCases, [.modern, .brand, .print])
        XCTAssertEqual(ReportVisualStyle.allCases.map(\.rawValue), ["modern", "brand", "print"])
        for style in ReportVisualStyle.allCases {
            let encoded = try JSONEncoder().encode(style)
            let decoded = try JSONDecoder().decode(ReportVisualStyle.self, from: encoded)
            XCTAssertEqual(decoded, style)
        }
    }
}
