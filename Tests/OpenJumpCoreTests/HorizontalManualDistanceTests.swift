import XCTest
@testable import OpenJumpCore

final class HorizontalManualDistanceTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let es = Locale(identifier: "es_ES")

    func testRangeBoundariesAndInvalidValues() {
        XCTAssertEqual(try? HorizontalManualDistance.validate(0.10), 0.10)
        XCTAssertEqual(try? HorizontalManualDistance.validate(6.00), 6.00)
        for invalid in [0.099, 6.001, 0, -1, .nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try HorizontalManualDistance.validate(invalid), "\(invalid)")
            XCTAssertFalse(HorizontalManualDistance.isValid(invalid))
        }
    }

    func testMeterFieldStatesAndLocaleComma() {
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "  ", unit: .meters, locale: en),
            .blank
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "2,43", unit: .meters, locale: en),
            .valid(2.43)
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "2,43", unit: .meters, locale: es),
            .valid(2.43)
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "abc", unit: .meters, locale: en),
            .invalid
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "0.09", unit: .meters, locale: en),
            .outOfRange
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "6.01", unit: .meters, locale: en),
            .outOfRange
        )
        // Ambiguous alternate three-digit separators are rejected.
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "1,000", unit: .meters, locale: en),
            .invalid
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "1.000", unit: .meters, locale: es),
            .invalid
        )
        // Locale decimal separator followed by three digits is accepted.
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "1.000", unit: .meters, locale: en),
            .valid(1.0)
        )
    }

    func testFeetBoundariesAndConversion() {
        // 0.33 ft = 0.100584 m (valid); 0.32 ft = 0.097536 m (too short).
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "0.33", unit: .feet, locale: en),
            .valid(0.33 * 0.3048)
        )
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "0.32", unit: .feet, locale: en),
            .outOfRange
        )
        // 19.68 ft = 5.998464 m (valid); 19.69 ft = 6.001512 m (too long).
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: "19.68", unit: .feet, locale: en))
        XCTAssertNil(HorizontalManualDistanceInput.parseMeters(text: "19.69", unit: .feet, locale: en))
        XCTAssertEqual(
            HorizontalManualDistanceInput.state(text: "20", unit: .feet, locale: en),
            .outOfRange
        )
    }

    func testFormattingAndUnitRebase() {
        XCTAssertEqual(HorizontalManualDistance.formatMeters(3.0, unit: .meters, locale: en), "3")
        XCTAssertEqual(HorizontalManualDistance.formatMeters(3.0, unit: .feet, locale: en), "9.84")
        let labels = HorizontalManualDistance.rangeLabels(unit: .feet, locale: en)
        XCTAssertEqual(labels.min, "0.33")
        // Inward display bounds: both advertised labels must themselves be valid.
        XCTAssertEqual(labels.max, "19.68")
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: labels.min, unit: .feet, locale: en))
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: labels.max, unit: .feet, locale: en))
        let meterLabels = HorizontalManualDistance.rangeLabels(unit: .meters, locale: en)
        XCTAssertEqual(meterLabels.min, "0.1")
        XCTAssertEqual(meterLabels.max, "6")
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: meterLabels.min, unit: .meters, locale: en))
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: meterLabels.max, unit: .meters, locale: en))

        let rebased = HorizontalManualDistanceInput.rebasedText(
            "3", from: .meters, to: .feet, locale: en
        )
        XCTAssertEqual(rebased, "9.843")
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: rebased, unit: .feet, locale: en))
        // Top and bottom of the range stay valid after a unit rebase.
        let topRebased = HorizontalManualDistanceInput.rebasedText(
            "6", from: .meters, to: .feet, locale: en
        )
        XCTAssertEqual(topRebased, "19.685")
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: topRebased, unit: .feet, locale: en))
        let minRebased = HorizontalManualDistanceInput.rebasedText(
            "0.10", from: .meters, to: .feet, locale: en
        )
        XCTAssertNotNil(HorizontalManualDistanceInput.parseMeters(text: minRebased, unit: .feet, locale: en))
        // Invalid text is preserved for the user to fix.
        XCTAssertEqual(
            HorizontalManualDistanceInput.rebasedText("oops", from: .meters, to: .feet, locale: en),
            "oops"
        )
    }
}
