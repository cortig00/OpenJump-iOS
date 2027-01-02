#if os(iOS)
import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class MobilityShareCardTests: XCTestCase {
    func testMobilityShareCardRendersAllFormatsThemesAndModes() {
        let single = SavedMobilityEvaluation(
            id: UUID(),
            ownerID: UUID(),
            createdAt: Date(),
            readings: [MobilityReading(test: .ankleLunge, left: 10.5, right: 8.2)],
            notes: "Test note"
        )
        let multi = SavedMobilityEvaluation(
            id: UUID(),
            ownerID: single.ownerID,
            createdAt: Date(),
            readings: [
                MobilityReading(test: .ankleLunge, left: 11.0, right: 10.5),
                MobilityReading(test: .hipInternalRotation, left: 32, right: 24),
                MobilityReading(test: .shoulderFlexion, left: 168, right: 165),
            ]
        )
        let insights = MobilitySummaryInsights.make(evaluation: multi, previous: single, units: .metric)
        XCTAssertEqual(insights.measuredCount, 3)
        XCTAssertEqual(insights.bilateralCount, 3)
        XCTAssertEqual(insights.symmetricCount, 2)
        XCTAssertEqual(insights.maxAsymmetry?.test, .hipInternalRotation)

        for eval in [single, multi] {
            for format in ShareCardFormat.allCases {
                for theme in ShareCardTheme.allCases {
                    for cb in [false, true] {
                        let image = MobilityShareCardRenderer.render(
                            evaluation: eval,
                            previous: nil,
                            athleteName: "Test Athlete",
                            format: format,
                            theme: theme,
                            colorblindMode: cb,
                            language: .es,
                            locale: Locale(identifier: "es_ES"),
                            units: .metric
                        )
                        XCTAssertEqual(image.size, format.size)
                    }
                }
            }
        }
    }
}
#endif
