#if os(iOS)
import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class ReportHeaderStylesTests: XCTestCase {
    func testAllVisualStylesRenderValidPDF() throws {
        let doc = ReportDocument(
            title: "CMJ Evaluation",
            subtitle: "Test Athlete",
            blocks: [
                .heroBanner(ReportHeroBanner(
                    badge: "OPENJUMP",
                    title: "CMJ Evaluation",
                    subtitle: "Test Athlete",
                    metadata: ["2026-12-29", "120 fps"],
                    statusLabel: "PR",
                    statusTone: .positive
                )),
                .paragraph("Verification body paragraph."),
            ]
        )
        let layout = try ReportPDFRenderer.paginate(doc)
        for style in ReportVisualStyle.allCases {
            for colorblind in [false, true] {
                let data = try ReportPDFRenderer.render(
                    document: doc,
                    layout: layout,
                    colorblindMode: colorblind,
                    visualStyle: style,
                    locale: Locale(identifier: "en_US")
                )
                XCTAssertTrue(data.starts(with: Data("%PDF-".utf8)), "Invalid PDF header for \(style) colorblind=\(colorblind)")
                XCTAssertGreaterThan(data.count, 500)
            }
        }
    }
}
#endif
