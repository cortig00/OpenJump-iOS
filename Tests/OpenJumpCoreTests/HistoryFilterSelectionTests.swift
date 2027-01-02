import XCTest
@testable import OpenJumpCore

final class HistoryFilterSelectionTests: XCTestCase {
    private let owner = UUID()

    private func evaluation(_ tests: [MobilityTest]) throws -> SavedMobilityEvaluation {
        try SavedMobilityEvaluation(
            ownerID: owner,
            readings: tests.map { MobilityReading(test: $0, left: 10, right: 20) }
        )
    }

    private func angle() throws -> SavedAngleAnalysis {
        let mark = try SavedAngleMark(
            id: UUID(), ordinal: 0, name: "Knee", colorArgb: 1, visible: true,
            pointAX: 0, pointAY: 0, pointBX: 10, pointBY: 0, pointCX: 10, pointCY: 10
        )
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0, assignedFrameIndex: 0, assignedPtsUs: 0,
            encodedWidth: 100, encodedHeight: 100, presentationWidth: 100, presentationHeight: 100,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: "\(UUID().uuidString.lowercased()).png",
            imageWidth: 100, imageHeight: 100, imageByteCount: 100,
            imageSha256: String(repeating: "a", count: 64), marks: [mark]
        )
        return try SavedAngleAnalysis(
            sessionKey: "angle-session", ownerID: owner, createdAt: Date(timeIntervalSince1970: 10),
            frames: [frame]
        )
    }

    func testFamilyBaselineIncludes() {
        let all = HistoryFilterSelection()
        XCTAssertTrue(all.includesJumps)
        XCTAssertTrue(all.includesFVP)
        XCTAssertTrue(all.includesEncoder)
        XCTAssertTrue(all.includesMobility)
        XCTAssertTrue(all.includesAngles)
        XCTAssertTrue(all.acceptsAngle(try! angle()))

        let jumps = HistoryFilterSelection(family: .jumps)
        XCTAssertTrue(jumps.includesJumps)
        XCTAssertTrue(jumps.includesFVP)
        XCTAssertFalse(jumps.includesEncoder)
        XCTAssertFalse(jumps.includesMobility)
        XCTAssertFalse(jumps.includesAngles)
        XCTAssertFalse(jumps.acceptsAngle(try! angle()))

        let encoder = HistoryFilterSelection(family: .encoder)
        XCTAssertFalse(encoder.includesJumps)
        XCTAssertTrue(encoder.includesEncoder)
        XCTAssertFalse(encoder.includesMobility)
        XCTAssertFalse(encoder.includesAngles)

        let mobility = HistoryFilterSelection(family: .mobility)
        XCTAssertFalse(mobility.includesJumps)
        XCTAssertFalse(mobility.includesEncoder)
        XCTAssertTrue(mobility.includesMobility)
        XCTAssertTrue(mobility.includesAngles)
    }

    func testNormalizationClearsDimensionsThatDoNotApply() {
        let jumpWithRegion = HistoryFilterSelection(family: .jumps, region: .ankle, method: .manual)
        XCTAssertEqual(jumpWithRegion.normalized, HistoryFilterSelection(family: .jumps))
        XCTAssertTrue(jumpWithRegion.includesJumps, "normalized jumps ignore stale region/method")
        XCTAssertFalse(jumpWithRegion.includesMobility)

        let encoderVideo = HistoryFilterSelection(family: .encoder, region: .knee, method: .video)
        XCTAssertEqual(encoderVideo.normalized, HistoryFilterSelection(family: .encoder))
        XCTAssertNil(encoderVideo.normalized.region)
        XCTAssertNil(encoderVideo.normalized.method)

        let mobilityVideo = HistoryFilterSelection(family: .mobility, region: .hip, method: .video)
        XCTAssertNil(mobilityVideo.normalized.region)
        XCTAssertEqual(mobilityVideo.normalized.method, .video)

        let allVideo = HistoryFilterSelection(region: .shoulder, method: .video)
        XCTAssertNil(allVideo.normalized.region)
        XCTAssertEqual(allVideo.normalized.method, .video)
        XCTAssertFalse(allVideo.includesJumps)
        XCTAssertFalse(allVideo.includesEncoder)
        XCTAssertFalse(allVideo.includesMobility)
        XCTAssertTrue(allVideo.includesAngles)
    }

    func testRegionNarrowsMobilityOnly() throws {
        let filter = HistoryFilterSelection(family: .all, region: .knee)
        XCTAssertFalse(filter.includesJumps)
        XCTAssertFalse(filter.includesEncoder)
        XCTAssertFalse(filter.includesAngles)
        XCTAssertTrue(filter.includesMobility)
        XCTAssertTrue(filter.acceptsMobility(try evaluation([.kneeFlexion, .ankleLunge])))
        XCTAssertTrue(filter.acceptsMobility(try evaluation([.elyTest])))
        XCTAssertFalse(filter.acceptsMobility(try evaluation([.ankleLunge, .hipFlexion])))
        XCTAssertFalse(filter.acceptsMobility(try evaluation([])))

        let ankle = HistoryFilterSelection(family: .mobility, region: .ankle)
        XCTAssertTrue(ankle.acceptsMobility(try evaluation([.anklePlantarflexion])))
        XCTAssertFalse(ankle.acceptsMobility(try evaluation([.shoulderFlexion])))
        // Family filter still excludes a non-matching family even with region.
        let jumpsAnkle = HistoryFilterSelection(family: .jumps, region: .ankle)
        XCTAssertFalse(jumpsAnkle.acceptsMobility(try evaluation([.ankleLunge])))
    }

    func testManualAndVideoMethodsPartitionMobilityAndAngles() throws {
        let manual = HistoryFilterSelection(method: .manual)
        XCTAssertTrue(manual.includesMobility)
        XCTAssertFalse(manual.includesAngles)
        XCTAssertFalse(manual.includesJumps)
        XCTAssertFalse(manual.includesEncoder)
        XCTAssertFalse(manual.includesFVP)
        XCTAssertTrue(manual.acceptsMobility(try evaluation([.hipFlexion])))
        XCTAssertFalse(manual.acceptsAngle(try angle()))

        let video = HistoryFilterSelection(method: .video)
        XCTAssertFalse(video.includesMobility)
        XCTAssertTrue(video.includesAngles)
        XCTAssertFalse(video.includesJumps)
        XCTAssertFalse(video.includesEncoder)
        XCTAssertFalse(video.acceptsMobility(try evaluation([.hipFlexion])))
        XCTAssertTrue(video.acceptsAngle(try angle()))

        // Region + manual is valid and narrows manual mobility.
        let manualKnee = HistoryFilterSelection(region: .knee, method: .manual)
        XCTAssertTrue(manualKnee.includesMobility)
        XCTAssertFalse(manualKnee.includesAngles)
        XCTAssertTrue(manualKnee.acceptsMobility(try evaluation([.kneeExtension])))
        XCTAssertFalse(manualKnee.acceptsMobility(try evaluation([.hipFlexion])))
        // Region + video normalizes region away and shows angles.
        let videoHip = HistoryFilterSelection(region: .hip, method: .video)
        XCTAssertTrue(videoHip.includesAngles)
        XCTAssertTrue(videoHip.acceptsAngle(try angle()))
    }

    func testFamilyMobilityWithMethodKeepsOnlyChosenSource() throws {
        let manual = HistoryFilterSelection(family: .mobility, method: .manual)
        XCTAssertTrue(manual.includesMobility)
        XCTAssertFalse(manual.includesAngles)
        XCTAssertTrue(manual.acceptsMobility(try evaluation([.elbowFlexion])))

        let video = HistoryFilterSelection(family: .mobility, method: .video)
        XCTAssertFalse(video.includesMobility)
        XCTAssertTrue(video.includesAngles)

        let plain = HistoryFilterSelection(family: .mobility)
        XCTAssertTrue(plain.acceptsMobility(try evaluation([.elbowFlexion])))
        XCTAssertTrue(plain.acceptsAngle(try angle()))
    }
}
