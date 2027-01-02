import XCTest
@testable import OpenJumpCore

final class MetricFormattingDeltaTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    func testNormalDeltasUseExistingFormatting() {
        XCTAssertEqual(
            formattedMetricDelta(2, key: "HEIGHT_CM", unit: "CENTIMETER", units: .metric, locale: en),
            "2.00 cm"
        )
        XCTAssertEqual(
            formattedMetricDelta(5, key: "HEIGHT_CM", unit: "CENTIMETER", units: .unitedStates, locale: en),
            "2 in"
        )
        XCTAssertEqual(
            formattedMetricDelta(0.4, key: "RSI", unit: "METER_PER_SECOND", units: .metric, locale: en),
            "0.4 m/s"
        )
    }

    func testSmallImprovementsStayNonZeroInImperialAndMetricUnits() {
        // 0.1 cm = 0.03937 in: standard 0...1-digit inches would render "0 in".
        let inches = formattedMetricDelta(
            0.1, key: "HEIGHT_CM", unit: "CENTIMETER", units: .unitedStates, locale: en
        )
        XCTAssertTrue(inches.hasSuffix("in"), inches)
        XCTAssertTrue(inches.contains(where: { "123456789".contains($0) }), inches)
        XCTAssertFalse(inches.hasPrefix("0 in"), inches)

        // 0.004 m/s = 0.0131 ft/s: standard 0...2 ft/s would render "0 ft/s".
        let speed = formattedMetricDelta(
            0.004, key: "RSI", unit: "METER_PER_SECOND", units: .unitedStates, locale: en
        )
        XCTAssertTrue(speed.hasSuffix("ft/s"), speed)
        XCTAssertTrue(speed.contains(where: { "123456789".contains($0) }), speed)

        // Tiny metric deltas also remain non-zero.
        let tinyMetric = formattedMetricDelta(
            0.004, key: "HEIGHT_CM", unit: "CENTIMETER", units: .metric, locale: en
        )
        XCTAssertTrue(tinyMetric.contains(where: { "123456789".contains($0) }), tinyMetric)
        XCTAssertTrue(tinyMetric.hasSuffix("cm"), tinyMetric)

        // Horizontal distance in feet.
        let feet = formattedMetricDelta(
            0.02, key: "DISTANCE_M", unit: "METER", units: .unitedStates, locale: en
        )
        XCTAssertTrue(feet.hasSuffix("ft"), feet)
        XCTAssertTrue(feet.contains(where: { "123456789".contains($0) }), feet)
    }

    func testLocalizedGroupingAndUnknownMetricFallback() {
        let es = Locale(identifier: "es_ES")
        let cm = formattedMetricDelta(
            1200, key: "HEIGHT_CM", unit: "CENTIMETER", units: .metric, locale: es
        )
        XCTAssertTrue(cm.contains("cm"), cm)
        XCTAssertTrue(cm.contains(where: { "123456789".contains($0) }), cm)
        // Unknown key/unit falls back to raw delta without conversion.
        let raw = formattedMetricDelta(
            0.004, key: "UNKNOWN", unit: "UNIT", units: .unitedStates, locale: en
        )
        XCTAssertTrue(raw.contains("UNIT"), raw)
        XCTAssertTrue(raw.contains(where: { "123456789".contains($0) }), raw)
        // Non-finite delta is not crashed into a numeric claim.
        XCTAssertFalse(formattedMetricDelta(.nan, key: "HEIGHT_CM", unit: "CENTIMETER", units: .metric, locale: en).isEmpty)
        XCTAssertFalse(formattedMetricDelta(.infinity, key: "HEIGHT_CM", unit: "CENTIMETER", units: .metric, locale: en).isEmpty)
    }
}
