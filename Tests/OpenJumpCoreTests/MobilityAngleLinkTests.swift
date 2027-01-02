import XCTest
@testable import OpenJumpCore

final class MobilityAngleLinkTests: XCTestCase {
    private let owner = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let otherOwner = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let evaluationID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let otherEvaluationID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private let nonce1 = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
    private let nonce2 = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!
    private let sha = String(repeating: "a", count: 64)

    private func key() -> String { UUID().uuidString.lowercased() + ".png" }

    private func mark(
        ordinal: Int = 0,
        name: String = "Knee flexion 1",
        a: (Double, Double) = (10, 50),
        b: (Double, Double) = (50, 50),
        c: (Double, Double) = (90, 90),
        visible: Bool = true
    ) throws -> SavedAngleMark {
        try SavedAngleMark(
            ordinal: ordinal, name: name, colorArgb: Int32(bitPattern: 0xFF33_66CC),
            visible: visible,
            pointAX: a.0, pointAY: a.1, pointBX: b.0, pointBY: b.1,
            pointCX: c.0, pointCY: c.1
        )
    }

    private func frame(
        ordinal: Int = 0,
        marks: [SavedAngleMark],
        width: Int = 100
    ) throws -> SavedAngleFrame {
        try SavedAngleFrame(
            ordinal: ordinal,
            assignedFrameIndex: ordinal + 10,
            assignedPtsUs: Int64(ordinal + 1) * 33_333,
            encodedWidth: width, encodedHeight: width,
            presentationWidth: width, presentationHeight: width,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: key(), imageWidth: width, imageHeight: width,
            imageByteCount: 1_000, imageSha256: sha,
            marks: marks
        )
    }

    private func analysis(
        id: UUID = UUID(),
        sessionKey: String,
        ownerID: UUID? = nil,
        createdAt: TimeInterval,
        formula: AngleReadingFormula? = nil,
        templateKey: String? = nil,
        frames: [SavedAngleFrame]
    ) throws -> SavedAngleAnalysis {
        try SavedAngleAnalysis(
            id: id,
            sessionKey: sessionKey,
            ownerID: ownerID ?? owner,
            createdAt: Date(timeIntervalSince1970: createdAt),
            updatedAt: Date(timeIntervalSince1970: createdAt),
            revision: 0,
            frames: frames,
            readingPreset: nil,
            readingFormula: formula,
            placementTemplateKey: templateKey
        )
    }

    private func evaluation(
        id: UUID? = nil,
        ownerID: UUID? = nil,
        test: MobilityTest = .kneeFlexion
    ) throws -> SavedMobilityEvaluation {
        try SavedMobilityEvaluation(
            id: id ?? evaluationID,
            ownerID: ownerID ?? owner,
            createdAt: Date(timeIntervalSince1970: 100),
            readings: [MobilityReading(test: test, left: 45, right: 50)],
            notes: ""
        )
    }

    func testMobilityTestTemplateMappingIsCompleteAndBijective() {
        var templates = Set<AnglePlacementTemplate>()
        for test in MobilityTest.allCases {
            let template = MobilityAngleLink.template(for: test)
            XCTAssertTrue(templates.insert(template).inserted, "duplicate template \(template)")
            XCTAssertEqual(MobilityAngleLink.test(for: template), test)
        }
        XCTAssertEqual(templates.count, MobilityTest.allCases.count)
        XCTAssertNil(MobilityAngleLink.test(for: .free))
        XCTAssertNil(MobilityAngleLink.test(for: .cervicalFlexion))
        XCTAssertNil(MobilityAngleLink.test(for: .cervicalExtension))
        XCTAssertEqual(MobilityAngleLink.template(for: .ankleLunge), .ankleDorsiflexion)
        XCTAssertEqual(MobilityAngleLink.template(for: .kneeAke9090), .kneeAke9090)
        XCTAssertEqual(MobilityAngleLink.template(for: .modifiedThomas), .modifiedThomas)
        XCTAssertEqual(MobilityAngleLink.template(for: .elyTest), .elyTest)
    }

    func testSessionKeyRoundTripAndMalformedInputs() {
        let key = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce1)
        XCTAssertEqual(key, "mobility:\(evaluationID.uuidString)#\(nonce1.uuidString)")
        XCTAssertEqual(MobilityAngleLink.evaluationID(fromSessionKey: key), evaluationID)
        XCTAssertTrue(MobilityAngleLink.isMobilityLinked(sessionKey: key))
        // Different nonce yields a distinct key for the same evaluation.
        let second = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce2)
        XCTAssertNotEqual(key, second)
        XCTAssertEqual(MobilityAngleLink.evaluationID(fromSessionKey: second), evaluationID)
        // Lowercase UUIDs parse to the same identity.
        XCTAssertEqual(
            MobilityAngleLink.evaluationID(
                fromSessionKey: "mobility:\(evaluationID.uuidString.lowercased())#\(nonce1.uuidString.lowercased())"
            ),
            evaluationID
        )
        // Strict two-UUID form: bare eval UUID, empty/non-UUID/extra/multi-#,
        // wrong prefix and extra suffix are all rejected.
        for malformed in [
            "", "mobility:", "mobility:#nonce", "mobility:not-a-uuid#x",
            UUID().uuidString,
            "mobility:\(evaluationID.uuidString)",
            "mobility:\(evaluationID.uuidString)#",
            "mobility:\(evaluationID.uuidString)#not-a-uuid",
            "mobility:\(evaluationID.uuidString)#\(nonce1.uuidString)#extra",
            "mobility:\(evaluationID.uuidString)#\(nonce1.uuidString)extra",
            "mobility:\(evaluationID.uuidString.dropLast())#\(nonce1.uuidString)",
            "mobility:\(evaluationID.uuidString)extra#\(nonce1.uuidString)",
            "Mobility:\(evaluationID.uuidString)#\(nonce1.uuidString)",
            "mobility:\0\(evaluationID.uuidString)#\(nonce1.uuidString)",
        ] {
            XCTAssertNil(MobilityAngleLink.evaluationID(fromSessionKey: malformed), malformed)
            XCTAssertFalse(MobilityAngleLink.isMobilityLinked(sessionKey: malformed), malformed)
        }
        // Session keys remain valid under SavedAngleAnalysis's 240-char cap.
        XCTAssertLessThanOrEqual(key.count, 240)
    }

    func testLinkedFramesFilterOwnerAndEvaluationAndUseFrozenFormula() throws {
        let eval = try evaluation()
        let rawPointMark = try mark() // interior 135°, A=(10,50), B=(50,50), C=(90,90)
        let linkedKey = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce1)
        let otherLinkedKey = MobilityAngleLink.sessionKey(evaluationID: otherEvaluationID, nonce: nonce2)

        func built(_ label: String, _ body: () throws -> SavedAngleAnalysis) throws -> SavedAngleAnalysis {
            do { return try body() } catch {
                XCTFail("fixture \(label) failed: \(error)")
                throw error
            }
        }
        let direct = try built("direct") { try analysis(
            sessionKey: linkedKey, createdAt: 200,
            formula: .direct, templateKey: "knee_flexion",
            frames: [try frame(ordinal: 0, marks: [rawPointMark])]
        ) }
        let supplementary = try built("supplementary") { try analysis(
            sessionKey: linkedKey, createdAt: 100,
            formula: .supplementary180, templateKey: "knee_flexion",
            frames: [try frame(ordinal: 0, marks: [try mark()]), try frame(ordinal: 1, marks: [try mark()])]
        ) }
        let otherEval = try built("otherEval") { try analysis(
            sessionKey: otherLinkedKey, createdAt: 50,
            formula: .direct, frames: [try frame(marks: [rawPointMark])]
        ) }
        let otherOwnerLinked = try built("otherOwner") { try analysis(
            sessionKey: linkedKey, ownerID: otherOwner, createdAt: 50,
            formula: .direct, frames: [try frame(marks: [rawPointMark])]
        ) }
        let unlinked = try built("unlinked") { try analysis(
            sessionKey: UUID().uuidString, createdAt: 50,
            formula: .direct, frames: [try frame(marks: [rawPointMark])]
        ) }
        let noValidAngle = try built("noValidAngle") { try analysis(
            sessionKey: linkedKey, createdAt: 300,
            formula: .direct, frames: [try frame(ordinal: 0, marks: [])]
        ) }
        let analyses = [direct, otherEval, supplementary, otherOwnerLinked, unlinked, noValidAngle]

        let linked = MobilityAngleLink.linkedAnalyses(for: eval, analyses: analyses)
        XCTAssertEqual(
            linked.map(\.id), [supplementary.id, direct.id, noValidAngle.id],
            "oldest first; unrelated owner/evaluation/session keys excluded (angle-less linked analysis stays in the raw list)"
        )

        let frames = MobilityAngleLink.linkedFrames(for: eval, analyses: analyses)
        XCTAssertEqual(frames.count, 3, "supplementary has 2 frames, direct has 1; empty frame skipped")
        XCTAssertEqual(frames.map(\.analysisID), [supplementary.id, supplementary.id, direct.id])
        XCTAssertEqual(frames.map(\.frameOrdinal), [0, 1, 0])
        XCTAssertEqual(frames.first?.displayTitleKey, "angle_template_knee_flexion_title")
        XCTAssertEqual(frames.first?.angles.count, 1)
        // Frozen formulas: supplementary 180 - 135 = 45; direct = 135.
        let supplementaryAngle = try XCTUnwrap(frames.first?.angles.first)
        XCTAssertEqual(supplementaryAngle.rawInteriorDegrees, 135, accuracy: 1e-6)
        XCTAssertEqual(supplementaryAngle.displayDegrees, 45, accuracy: 1e-6)
        XCTAssertEqual(supplementaryAngle.mobilityValue, 45, accuracy: 1e-6)
        let directAngle = try XCTUnwrap(frames.last?.angles.first)
        XCTAssertEqual(directAngle.displayDegrees, 135, accuracy: 1e-6)
        XCTAssertEqual(directAngle.qualifier, .none)
        XCTAssertEqual(frames.first?.imageKey.count, 40)
        XCTAssertEqual(frames.first?.imageByteCount, 1_000)
        XCTAssertEqual(frames.first?.assignedFrameIndex, 10)
        // History badge unit matches detail rows: frames (supplementary 2 +
        // direct 1), excluding empty-frame and unrelated analyses.
        XCTAssertEqual(
            MobilityAngleLink.linkedFrameCounts(evaluations: [eval], analyses: analyses)[evaluationID],
            3
        )
    }

    func testLinkedCountsPerEvaluation() throws {
        let eval = try evaluation()
        let other = try evaluation(id: otherEvaluationID, test: .hipFlexion)
        let mark = try mark()
        let linkedKey1 = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce1)
        let linkedKey2 = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce2)
        let otherKey = MobilityAngleLink.sessionKey(evaluationID: otherEvaluationID, nonce: nonce1)
        let analyses = [
            try analysis(sessionKey: linkedKey1, createdAt: 10, formula: .direct, frames: [try frame(marks: [mark])]),
            try analysis(sessionKey: linkedKey1, createdAt: 20, formula: .direct, frames: [try frame(marks: [mark])]),
            try analysis(sessionKey: linkedKey2, createdAt: 30, formula: .direct, frames: [try frame(marks: [mark])]),
            try analysis(sessionKey: otherKey, createdAt: 40, formula: .direct, frames: [try frame(marks: [mark])]),
            // Counts count analyses with valid angles, not frames or analyses
            // with empty marks.
            try analysis(sessionKey: linkedKey2, createdAt: 50, formula: .direct, frames: [try frame(marks: [])]),
        ]
        let counts = MobilityAngleLink.linkedFrameCounts(evaluations: [eval, other], analyses: analyses)
        XCTAssertEqual(counts[evaluationID], 3, "frames with valid angles, not analyses")
        XCTAssertEqual(counts[otherEvaluationID], 1)
        XCTAssertNil(counts[UUID()])
        XCTAssertFalse(MobilityAngleLink.linkedFrames(
            for: eval, analyses: [try analysis(sessionKey: linkedKey2, createdAt: 1, formula: .direct, frames: [try frame(marks: [])])]
        ).isEmpty == false)
    }

    func testUnownedLegacyAndEqualCreatedAtTieOrdering() throws {
        let eval = try evaluation()
        let sampleMark = try mark()
        let key = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce1)
        // An unowned legacy analysis can never link, even with a mobility key.
        let unowned = try SavedAngleAnalysis(
            id: UUID(uuidString: "77777777-7777-4777-8777-777777777777")!,
            sessionKey: key, ownerID: nil,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 10),
            revision: 0, frames: [try frame(marks: [sampleMark])],
            readingPreset: nil, readingFormula: .direct, placementTemplateKey: nil
        )
        XCTAssertTrue(MobilityAngleLink.linkedFrames(for: eval, analyses: [unowned]).isEmpty)
        let counts = MobilityAngleLink.linkedFrameCounts(evaluations: [eval], analyses: [unowned])
        XCTAssertTrue(counts.isEmpty)

        // Equal createdAt resolves by UUID string deterministically.
        let idA = UUID(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!
        let idB = UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!
        let a = try analysis(id: idA, sessionKey: key, createdAt: 500, formula: .direct, frames: [try frame(marks: [try mark()])])
        let b = try analysis(id: idB, sessionKey: key, createdAt: 500, formula: .direct, frames: [try frame(marks: [try mark()])])
        let linked = MobilityAngleLink.linkedAnalyses(for: eval, analyses: [a, b])
        XCTAssertEqual(linked.map { $0.id }, [idB, idA])
        XCTAssertEqual(MobilityAngleLink.linkedFrameCounts(evaluations: [eval], analyses: [a, b])[evaluationID], 2)
    }

    func testLinkedFramesPreserveSignedQualifierUnderFrozenFormula() throws {
        let eval = try evaluation()
        let key = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: nonce1)
        // Hyperextension: B lies below the A–C line in image coordinates, so
        // knee extension signed yields a negative display reading and the
        // hyperextension qualifier from the frozen formula.
        let hyperextensionMark = try mark(a: (10, 50), b: (50, 60), c: (90, 50))
        let analysis = try analysis(
            sessionKey: key, createdAt: 10, formula: .kneeExtensionSigned,
            templateKey: "knee_extension",
            frames: [try frame(marks: [hyperextensionMark])]
        )
        let frames = MobilityAngleLink.linkedFrames(for: eval, analyses: [analysis])
        let angle = try XCTUnwrap(frames.first?.angles.first)
        XCTAssertEqual(angle.qualifier, .hyperextension)
        XCTAssertLessThan(angle.displayDegrees, 0, "signed hyperextension deficit is negative")
        XCTAssertEqual(angle.mobilityValue, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(angle.rawInteriorDegrees, 0)
    }
}
