import XCTest
@testable import OpenJumpCore

/// P2-8 longitudinal angle trends and previous-session comparisons.
final class AngleTrendSeriesTests: XCTestCase {
    private func fixedUUID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!
    }

    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + seconds) }

    private func r3(_ value: Double?) -> Double? {
        value.map { ($0 * 1000).rounded() / 1000 }
    }

    private func r3(_ values: [Double?]) -> [Double?] {
        values.map { r3($0) }
    }

    private func rnd(_ value: Double?) -> Double? { r3(value) }

    /// Builds a valid model then re-decodes mutated JSON so defensive code
    /// paths for corrupted/legacy unmeasurable triples can be exercised
    /// (the public initializers reject unmeasurable geometry).
    private func decodedWithCorruptedMarks(
        _ analysis: SavedAngleAnalysis,
        names: Set<String>
    ) throws -> SavedAngleAnalysis {
        let data = try JSONEncoder().encode(analysis)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var frames = try XCTUnwrap(object["frames"] as? [[String: Any]])
        for index in frames.indices {
            var marks = try XCTUnwrap(frames[index]["marks"] as? [[String: Any]])
            for markIndex in marks.indices {
                let name = marks[markIndex]["name"] as? String ?? ""
                guard names.contains(name) else { continue }
                // Coincident A/B -> unmeasurable.
                marks[markIndex]["pointAX"] = 5.0
                marks[markIndex]["pointAY"] = 5.0
                marks[markIndex]["pointBX"] = 5.0
                marks[markIndex]["pointBY"] = 5.0
                marks[markIndex]["pointCX"] = 15.0
                marks[markIndex]["pointCY"] = 5.0
            }
            frames[index]["marks"] = marks
        }
        object["frames"] = frames
        return try JSONDecoder().decode(SavedAngleAnalysis.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// Raw interior angle at B: A=(0,0), B=(10,0), C chosen so that ∠ABC is
    /// 60° (raw60), 120° (raw120) or 90° (raw90). `supplementary180` maps
    /// 60→120, 120→60, 90→90.
    private func mark(
        id: Int,
        ordinal: Int = 0,
        name: String,
        raw: Double,
        color: Int32 = 1
    ) throws -> SavedAngleMark {
        let c: (Double, Double)
        switch raw {
        case 60: c = (5, 8.660254037844386)
        case 120: c = (15, 8.660254037844386)
        default: c = (10, 10)
        }
        return try SavedAngleMark(
            id: fixedUUID(id), ordinal: ordinal, name: name, colorArgb: color, visible: true,
            pointAX: 0, pointAY: 0, pointBX: 10, pointBY: 0,
            pointCX: c.0, pointCY: c.1
        )
    }

    private func frame(
        id: Int,
        ordinal: Int = 0,
        frameIndex: Int = 1,
        marks: [SavedAngleMark]
    ) throws -> SavedAngleFrame {
        try SavedAngleFrame(
            id: fixedUUID(100 + id), ordinal: ordinal,
            assignedFrameIndex: frameIndex, reportedFrameIndex: frameIndex,
            assignedPtsUs: Int64(frameIndex) * 33_333, reportedPtsUs: Int64(frameIndex) * 33_333,
            encodedWidth: 1000, encodedHeight: 1000,
            presentationWidth: 1000, presentationHeight: 1000,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: "\(fixedUUID(200 + id).uuidString.lowercased()).png",
            imageWidth: 1000, imageHeight: 1000, imageByteCount: 10,
            imageSha256: String(repeating: "a", count: 64), marks: marks
        )
    }

    private func analysis(
        id: Int,
        sessionKey: String,
        ownerID: UUID?,
        createdAt: TimeInterval,
        updatedAt: TimeInterval? = nil,
        revision: Int = 0,
        frames: [SavedAngleFrame],
        templateKey: String? = "knee_flexion",
        side: AngleBodySide? = .left,
        preset: AngleClinicalPreset = .kneeFlexion,
        formula: AngleReadingFormula? = nil,
        origin: String? = nil
    ) throws -> SavedAngleAnalysis {
        try SavedAngleAnalysis(
            id: fixedUUID(id), sessionKey: sessionKey, ownerID: ownerID,
            createdAt: date(createdAt), updatedAt: date(updatedAt ?? createdAt),
            revision: revision, frames: frames,
            readingPreset: preset, readingFormula: formula,
            placementTemplateKey: templateKey, side: side, originSessionKey: origin
        )
    }

    func testCatalogResolvesBuiltInCustomMissingAndGuides() throws {
        let custom = try AngleCustomTemplate(
            id: fixedUUID(1), name: "Team Knee", baseTemplate: .shoulderInternalRotation,
            landmarkA: "Hip override", landmarkB: nil, landmarkC: nil,
            setupNote: "Side view", defaultPreset: .kneeFlexion
        )
        let archived = try AngleCustomTemplate(
            id: fixedUUID(2), name: "Old Knee", baseTemplate: .free,
            landmarkA: "A only", defaultPreset: .direct, archivedAt: date(10)
        )
        let catalog = AngleTemplateCatalog(templates: [custom, archived])
        XCTAssertEqual(catalog.activeTemplates.map(\.id), [custom.id])

        let builtIn = catalog.resolve("knee_flexion")
        XCTAssertEqual(builtIn, .builtIn(.kneeFlexion))
        XCTAssertEqual(builtIn.title, .localizedKey("angle_template_knee_flexion_title"))
        XCTAssertEqual(builtIn.autoAxis, .none)
        XCTAssertNotNil(builtIn.guide)
        if case .localizedKey(let key) = builtIn.guide?.landmarkA {
            XCTAssertEqual(key, "angle_template_knee_a")
        } else { XCTFail("built-in landmark A must localize") }

        let resolvedCustom = catalog.resolve(custom.templateKey)
        XCTAssertEqual(resolvedCustom, .custom(custom))
        XCTAssertEqual(resolvedCustom.title, .literal("Team Knee"))
        XCTAssertEqual(resolvedCustom.guide?.landmarkA, .literal("Hip override"))
        XCTAssertEqual(resolvedCustom.guide?.landmarkB, .localizedKey("angle_template_shoulder_internal_rotation_b"))
        XCTAssertEqual(resolvedCustom.guide?.landmarkC, .localizedKey("angle_template_shoulder_internal_rotation_c"))
        XCTAssertEqual(resolvedCustom.guide?.setup, .literal("Side view"))
        XCTAssertEqual(resolvedCustom.autoAxis, .verticalUp)

        let resolvedArchived = catalog.resolve(archived.templateKey)
        XCTAssertEqual(resolvedArchived, .custom(archived))
        XCTAssertEqual(resolvedArchived.guide?.landmarkA, .literal("A only"))
        XCTAssertNil(resolvedArchived.guide?.landmarkB)
        XCTAssertNil(resolvedArchived.guide?.setup)
        XCTAssertEqual(resolvedArchived.autoAxis, .none)

        let missing = catalog.resolve("custom:\(fixedUUID(999).uuidString.lowercased())")
        XCTAssertEqual(missing, .missingCustom)
        XCTAssertEqual(missing.title, .localizedKey("angles.template.customMissing"))
        XCTAssertNil(missing.guide)
        XCTAssertEqual(catalog.resolve(nil), .none)
        XCTAssertEqual(catalog.resolve(""), .none)
        XCTAssertEqual(catalog.resolve("unknown_key"), .none)
        XCTAssertNil(catalog.resolve("unknown_key").title)
        XCTAssertEqual(catalog.resolve("free"), .builtIn(.free))
        XCTAssertNil(catalog.resolve("free").guide)
        // Early 1.2 camelCase/direct aliases canonicalize to the same built-ins.
        XCTAssertEqual(catalog.resolve("kneeFlexion"), .builtIn(.kneeFlexion))
        XCTAssertEqual(catalog.resolve("direct"), .builtIn(.free))
        XCTAssertEqual(catalog.resolve("modifiedThomasSigned"), .builtIn(.modifiedThomas))
        XCTAssertEqual(catalog.resolve("shoulderFlexion"), .builtIn(.shoulderFlexion))
    }

    func testGroupingByOwnerTemplateSideFormulaAndMark() throws {
        let ana = fixedUUID(1), bob = fixedUUID(2)
        let knee60 = try frame(id: 1, marks: [try mark(id: 1, name: "Knee", raw: 60)])
        let knee120 = try frame(id: 2, marks: [try mark(id: 2, name: "Knee", raw: 120)])
        let hip = try frame(id: 3, marks: [try mark(id: 3, name: "Hip", raw: 60)])
        let analyses = [
            // Same owner/side/template/formula/mark, two sessions (60→120 and
            // raw 120→60 display).
            try analysis(id: 10, sessionKey: "a-1", ownerID: ana, createdAt: 10,
                         frames: [knee60], side: .left),
            try analysis(id: 11, sessionKey: "a-2", ownerID: ana, createdAt: 20,
                         frames: [knee120], side: .left),
            // Right side: separate series.
            try analysis(id: 12, sessionKey: "a-r", ownerID: ana, createdAt: 15,
                         frames: [knee60], side: .right),
            // Unspecified side: separate series.
            try analysis(id: 13, sessionKey: "a-n", ownerID: ana, createdAt: 16,
                         frames: [knee60], side: nil),
            // Direct formula despite knee flexion preset: separate series.
            try analysis(id: 14, sessionKey: "a-f", ownerID: ana, createdAt: 17,
                         frames: [knee60], side: .left, formula: .direct),
            // Different mark -> separate series.
            try analysis(id: 15, sessionKey: "a-hip", ownerID: ana, createdAt: 18,
                         frames: [hip], side: .left),
            // Nil template normalizes to free key.
            try analysis(id: 16, sessionKey: "a-free", ownerID: ana, createdAt: 19,
                         frames: [knee60], templateKey: nil, side: .left),
            // Other owner -> separate series.
            try analysis(id: 17, sessionKey: "b-1", ownerID: bob, createdAt: 11,
                         frames: [knee60], side: .left)
        ]
        let report = AngleTrendSeriesBuilder.build(from: analyses)
        XCTAssertEqual(report.series.count, 7)
        XCTAssertEqual(report.excludedUnownedAnalysisCount, 0)
        XCTAssertEqual(report.collapsedRevisionCount, 0)
        XCTAssertEqual(report.skippedUnmeasurableReadingCount, 0)

        let leftKnee = report.series.first {
            $0.key.ownerID == ana && $0.key.side == .left
                && $0.key.templateKey == "knee_flexion" && $0.key.markKey == "knee"
                && $0.key.formula == .supplementary180
        }
        XCTAssertEqual(leftKnee?.markName, "Knee")
        XCTAssertEqual(leftKnee?.sessions.map(\.sessionDate), [date(10), date(20)])
        XCTAssertEqual(r3(leftKnee?.sessions.map { $0.primaryReading?.displayDegrees } ?? []), [120, 60])
        XCTAssertEqual(leftKnee?.points.map(\.deltaDisplayDegrees), [nil, -60])
        XCTAssertEqual(leftKnee?.points[1].previous?.analysisID, fixedUUID(10))
        XCTAssertEqual(leftKnee?.key.side, .left)

        let rightKnee = report.series.first { $0.key.ownerID == ana && $0.key.side == .right }
        XCTAssertEqual(rightKnee?.sessions.count, 1)
        let unspecified = report.series.first {
            $0.key.ownerID == ana && $0.key.side == nil && $0.key.templateKey == "knee_flexion"
                && $0.key.markKey == "knee" && $0.key.formula == .supplementary180
        }
        XCTAssertEqual(unspecified?.sessions.count, 1)
        let direct = report.series.first { $0.key.formula == .direct }
        XCTAssertEqual(r3(direct?.sessions.first?.primaryReading?.displayDegrees), 60)
        let hipSeries = report.series.first { $0.key.markKey == "hip" }
        XCTAssertEqual(hipSeries?.sessions.count, 1)
        let freeSeries = report.series.first {
            $0.key.ownerID == ana && $0.key.templateKey == "free" && $0.key.markKey == "knee"
        }
        XCTAssertEqual(freeSeries?.sessions.count, 1)
        let bobSeries = report.series.filter { $0.key.ownerID == bob }
        XCTAssertEqual(bobSeries.count, 1)
        // Deterministic order independent of input order.
        XCTAssertEqual(AngleTrendSeriesBuilder.build(from: analyses.reversed()).series, report.series)
    }

    func testUnmeasurableReadingsSkippedAndUnownedExcluded() throws {
        let owner = fixedUUID(1)
        let bad = try mark(id: 30, ordinal: 0, name: "Bad", raw: 60)
        let flat = try mark(id: 31, ordinal: 1, name: "Flat", raw: 60)
        let good = try mark(id: 32, ordinal: 2, name: "Knee", raw: 60)
        let mixedValid = try analysis(
            id: 40, sessionKey: "mixed", ownerID: owner, createdAt: 10,
            frames: [try frame(id: 10, marks: [bad, flat, good])]
        )
        let allBadValid = try analysis(
            id: 41, sessionKey: "all-bad", ownerID: owner, createdAt: 20,
            frames: [try frame(id: 11, marks: [bad, flat])]
        )
        let unownedValid = try analysis(
            id: 42, sessionKey: "unowned", ownerID: nil, createdAt: 30,
            frames: [try frame(id: 12, marks: [bad, flat])]
        )
        let analyses = [
            try decodedWithCorruptedMarks(mixedValid, names: ["Bad", "Flat"]),
            try decodedWithCorruptedMarks(allBadValid, names: ["Bad", "Flat"]),
            try decodedWithCorruptedMarks(unownedValid, names: ["Bad", "Flat"])
        ]
        let report = AngleTrendSeriesBuilder.build(from: analyses)
        XCTAssertEqual(report.series.count, 1)
        XCTAssertEqual(report.skippedUnmeasurableReadingCount, 4, "two bad readings in mixed + two in allBad; unowned excluded before readings")
        XCTAssertEqual(report.excludedUnownedAnalysisCount, 1)
        let series = try XCTUnwrap(report.series.first)
        XCTAssertEqual(series.sessions.count, 1)
        XCTAssertEqual(series.sessions[0].readings.count, 1)
        XCTAssertEqual(r3(series.sessions[0].primaryReading?.displayDegrees), 120)
        XCTAssertEqual(series.sessions[0].primaryReading?.qualifier, AngleClinicalQualifier.none)
        XCTAssertEqual(series.sessions[0].primaryReading?.assignedFrameIndex, 1)
    }

    func testRevisionCollapseAndLatestRevisionWins() throws {
        let owner = fixedUUID(1)
        // Revision 1 (earlier date) raw 60 -> display 120; revision 2 latest
        // raw 120 -> display 60. Session date is the earliest revision date.
        let rev1 = try analysis(id: 50, sessionKey: "rev-1", ownerID: owner, createdAt: 10,
                                updatedAt: 15, revision: 1,
                                frames: [try frame(id: 20, marks: [try mark(id: 50, name: "Knee", raw: 60)])],
                                origin: "origin-A")
        let rev2 = try analysis(id: 51, sessionKey: "rev-2", ownerID: owner, createdAt: 20,
                                updatedAt: 25, revision: 2,
                                frames: [try frame(id: 21, marks: [try mark(id: 51, name: "Knee", raw: 120)])],
                                origin: "origin-A")
        // Independent legacy session with its own origin/session key.
        let legacy = try analysis(id: 52, sessionKey: "legacy-session", ownerID: owner, createdAt: 30,
                                  frames: [try frame(id: 22, marks: [try mark(id: 52, name: "Knee", raw: 60)])],
                                  origin: nil)
        let report = AngleTrendSeriesBuilder.build(from: [rev1, rev2, legacy])
        XCTAssertEqual(report.collapsedRevisionCount, 1)
        let series = try XCTUnwrap(report.series.first)
        XCTAssertEqual(series.sessions.count, 2)
        XCTAssertEqual(series.sessions[0].analysisID, rev2.id)
        XCTAssertEqual(series.sessions[0].originKey, "origin-A")
        XCTAssertEqual(series.sessions[0].sessionDate, date(10))
        XCTAssertEqual(r3(series.sessions[0].primaryReading?.displayDegrees), 60)
        XCTAssertEqual(series.sessions[1].analysisID, legacy.id)
        XCTAssertEqual(series.sessions[1].sessionDate, date(30))
        XCTAssertEqual(r3(series.sessions[1].primaryReading?.displayDegrees), 120)
        XCTAssertEqual(series.points[1].deltaDisplayDegrees, 60)
        XCTAssertEqual(series.points[1].previous?.originKey, "origin-A")

        // Same revision number: updatedAt/createdAt/id tie-break deterministically.
        let tieA = try analysis(id: 53, sessionKey: "tie-a", ownerID: owner, createdAt: 40,
                                updatedAt: 50, revision: 2,
                                frames: [try frame(id: 23, marks: [try mark(id: 53, name: "Knee", raw: 60)])],
                                origin: "origin-tie")
        let tieB = try analysis(id: 54, sessionKey: "tie-b", ownerID: owner, createdAt: 41,
                                updatedAt: 50, revision: 2,
                                frames: [try frame(id: 24, marks: [try mark(id: 54, name: "Knee", raw: 120)])],
                                origin: "origin-tie")
        XCTAssertEqual(AngleTrendSeriesBuilder.latestRevisionsByOrigin([tieA, tieB]).map(\.id), [tieB.id])
        XCTAssertEqual(AngleTrendSeriesBuilder.latestRevisionsByOrigin([tieB, tieA]).map(\.id), [tieB.id])
    }

    func testMultipleFramesMarksPrimaryRangeAndDuplicateNames() throws {
        let owner = fixedUUID(1)
        let f0 = try frame(id: 30, ordinal: 0, frameIndex: 10, marks: [
            try mark(id: 60, ordinal: 0, name: "Knee", raw: 60),
            try mark(id: 61, ordinal: 1, name: "knee", raw: 120)
        ])
        let f1 = try frame(id: 31, ordinal: 1, frameIndex: 20, marks: [
            try mark(id: 62, ordinal: 0, name: "KNEE ", raw: 120),
            try mark(id: 63, ordinal: 1, name: "Hip", raw: 60)
        ])
        let duplicateSameFrame = try frame(id: 32, ordinal: 0, marks: [
            try mark(id: 64, ordinal: 0, name: "Knee", raw: 60),
            try mark(id: 65, ordinal: 1, name: "Knee", raw: 120)
        ])
        let a = try analysis(id: 70, sessionKey: "s-1", ownerID: owner, createdAt: 10,
                             frames: [f0, f1])
        let b = try analysis(id: 71, sessionKey: "s-2", ownerID: owner, createdAt: 20,
                             frames: [duplicateSameFrame])
        let report = AngleTrendSeriesBuilder.build(from: [a, b])
        let knee = try XCTUnwrap(report.series.first { $0.key.markKey == "knee" })
        XCTAssertEqual(knee.markName, "Knee")
        XCTAssertEqual(knee.sessions.count, 2)
        // First session: readings ordered by frame ordinal then mark ordinal.
        let first = knee.sessions[0]
        XCTAssertEqual(first.readings.map(\.frameOrdinal), [0, 0, 1])
        XCTAssertEqual(first.readings.map(\.markOrdinal), [0, 1, 0])
        XCTAssertEqual(first.readings.map(\.assignedFrameIndex), [10, 10, 20])
        XCTAssertEqual(r3(first.readings.map(\.displayDegrees)), [120, 60, 60])
        XCTAssertEqual(r3(first.primaryReading?.displayDegrees), 120)
        XCTAssertEqual(r3(first.minDisplayDegrees), 60)
        XCTAssertEqual(r3(first.maxDisplayDegrees), 120)
        XCTAssertEqual(r3(first.displayRangeDegrees), 60)
        XCTAssertTrue(first.hasMultipleReadings)
        // Second session duplicates in same frame are both kept, not averaged.
        let second = knee.sessions[1]
        XCTAssertEqual(second.readings.count, 2)
        XCTAssertEqual(second.readings.map(\.markOrdinal), [0, 1])
        XCTAssertEqual(r3(second.readings.map(\.displayDegrees)), [120, 60])
        XCTAssertEqual(r3(second.primaryReading?.displayDegrees), 120)
        XCTAssertEqual(r3(second.displayRangeDegrees), 60)
        XCTAssertEqual(knee.points[1].deltaDisplayDegrees, 0)

        let hip = try XCTUnwrap(report.series.first { $0.key.markKey == "hip" })
        XCTAssertEqual(hip.sessions.count, 1)
        XCTAssertEqual(hip.sessions[0].readings.count, 1)
        XCTAssertFalse(hip.sessions[0].hasMultipleReadings)
        XCTAssertEqual(hip.sessions[0].displayRangeDegrees, 0)
    }

    func testPreviousComparableExcludesSameOriginOtherSeriesAndSameDate() throws {
        let owner = fixedUUID(1), other = fixedUUID(2)
        func make(id: Int, key: String, createdAt: TimeInterval, origin: String?,
                  side: AngleBodySide? = .left, template: String? = "knee_flexion",
                  markName: String = "Knee") throws -> SavedAngleAnalysis {
            try analysis(
                id: id, sessionKey: key, ownerID: owner, createdAt: createdAt,
                frames: [try frame(id: 100 + id, marks: [try mark(id: 100 + id, name: markName, raw: 60)])],
                templateKey: template, side: side, origin: origin
            )
        }
        let current = try make(id: 80, key: "cur-key", createdAt: 100, origin: "origin-cur")
        let earlierTieA = try make(id: 81, key: "tie-a", createdAt: 40, origin: "origin-a")
        let earlierTieB = try make(id: 82, key: "tie-b", createdAt: 40, origin: "origin-b")
        let later = try make(id: 83, key: "later", createdAt: 60, origin: "origin-z")
        let sameDate = try make(id: 84, key: "same-date", createdAt: 100, origin: "origin-same-date")
        let otherSide = try make(id: 85, key: "other-side", createdAt: 70, origin: "origin-side", side: .right)
        let otherTemplate = try make(id: 86, key: "other-template", createdAt: 70, origin: "origin-template", template: "hip_flexion")
        let otherMark = try make(id: 87, key: "other-mark", createdAt: 70, origin: "origin-mark", markName: "Hip")
        let otherOwner = try analysis(
            id: 88, sessionKey: "other-owner", ownerID: other, createdAt: 70,
            frames: [try frame(id: 188, marks: [try mark(id: 188, name: "Knee", raw: 60)])],
            origin: "origin-other"
        )
        // Same external origin key but different owner must not mix: not same owner.
        let analyses = [current, earlierTieA, earlierTieB, later, sameDate, otherSide, otherTemplate, otherMark, otherOwner]
        let report = AngleTrendSeriesBuilder.build(from: analyses)
        let series = try XCTUnwrap(report.series.first {
            $0.key.ownerID == owner && $0.key.side == .left
                && $0.key.templateKey == "knee_flexion" && $0.key.markKey == "knee"
        })
        // Sessions: earlierTieA/B (date 40), later (date 60), current (date 100), sameDate (date 100).
        XCTAssertEqual(series.sessions.count, 5)
        // Latest earlier by date then originKey: later (60, origin-z) wins over 40 ties.
        let currentSession = try XCTUnwrap(series.sessions.first { $0.originKey == "origin-cur" })
        let previous = AngleTrendSeriesBuilder.previousComparable(to: currentSession, in: series.sessions)
        XCTAssertEqual(previous?.originKey, "origin-z")
        // Same-date session is not strictly earlier.
        let sameDateSession = try XCTUnwrap(series.sessions.first { $0.originKey == "origin-same-date" })
        let sameDatePrevious = AngleTrendSeriesBuilder.previousComparable(to: sameDateSession, in: series.sessions)
        XCTAssertEqual(sameDatePrevious?.originKey, "origin-z")
        // Earliest sessions have no previous.
        let earliest = try XCTUnwrap(series.sessions.first)
        XCTAssertNil(AngleTrendSeriesBuilder.previousComparable(to: earliest, in: series.sessions))
        // Each series has its own previous: other side/template/mark/owner each only one session.
        let otherSeries = report.series.filter {
            $0.key.ownerID == owner && ($0.key.side == .right || $0.key.templateKey == "hip_flexion" || $0.key.markKey == "hip")
        }
        XCTAssertEqual(otherSeries.count, 3)
        for value in otherSeries { XCTAssertNil(value.points.first?.previous) }
        let otherOwnerSeries = try XCTUnwrap(report.series.first { $0.key.ownerID == other })
        XCTAssertEqual(otherOwnerSeries.sessions.count, 1)
    }

    func testSessionComparisonCurrentVsPreviousAndFirstSessionAndOldRevision() throws {
        let owner = fixedUUID(1)
        let session1 = try analysis(id: 90, sessionKey: "s1", ownerID: owner, createdAt: 10,
                                    frames: [try frame(id: 190, marks: [try mark(id: 190, name: "Knee", raw: 60)])],
                                    origin: "origin-1")
        let session2 = try analysis(id: 91, sessionKey: "s2", ownerID: owner, createdAt: 20,
                                    frames: [try frame(id: 191, marks: [
                                        try mark(id: 191, ordinal: 0, name: "Knee", raw: 120),
                                        try mark(id: 192, ordinal: 1, name: "Hip", raw: 60)
                                    ])], origin: "origin-2")
        let comparison2 = AngleTrendSeriesBuilder.sessionComparison(for: session2, analyses: [session1, session2])
        XCTAssertEqual(comparison2.currentSessionDate, date(20))
        XCTAssertEqual(comparison2.deltas.count, 2)
        let hip = try XCTUnwrap(comparison2.deltas.first { $0.markKey == "hip" })
        XCTAssertNil(hip.previous)
        XCTAssertNil(hip.deltaDisplayDegrees)
        let knee = try XCTUnwrap(comparison2.deltas.first { $0.markKey == "knee" })
        XCTAssertEqual(r3(knee.current.displayDegrees), 60)
        XCTAssertEqual(r3(knee.previous?.displayDegrees), 120)
        XCTAssertEqual(knee.previousSessionDate, date(10))
        XCTAssertEqual(knee.deltaDisplayDegrees, -60)
        XCTAssertFalse(comparison2.isFirstSession)

        let comparison1 = AngleTrendSeriesBuilder.sessionComparison(for: session1, analyses: [session1, session2])
        XCTAssertTrue(comparison1.isFirstSession)
        XCTAssertEqual(comparison1.deltas.count, 1)
        XCTAssertNil(comparison1.deltas[0].previous)
        XCTAssertNil(comparison1.deltas[0].deltaDisplayDegrees)

        // Old revision displayed: current reading comes from the displayed
        // row (raw 60 -> 120), previous from collapsed earlier session
        // (raw 60 -> 120); delta 0, and latest revision of own origin never
        // becomes "previous".
        let oldRev = try analysis(id: 92, sessionKey: "s2-old", ownerID: owner, createdAt: 15,
                                  revision: 1,
                                  frames: [try frame(id: 193, marks: [try mark(id: 193, name: "Knee", raw: 60)])],
                                  origin: "origin-2")
        let comparisonOld = AngleTrendSeriesBuilder.sessionComparison(for: oldRev, analyses: [session1, oldRev, session2])
        XCTAssertEqual(comparisonOld.currentSessionDate, date(15))
        let kneeOld = try XCTUnwrap(comparisonOld.deltas.first { $0.markKey == "knee" })
        XCTAssertEqual(r3(kneeOld.current.displayDegrees), 120)
        XCTAssertEqual(r3(kneeOld.previous?.displayDegrees), 120)
        XCTAssertEqual(kneeOld.previousSessionDate, date(10))
        XCTAssertEqual(kneeOld.deltaDisplayDegrees, 0)

        // Unowned current: no per-athlete previous; deltas still describe the row.
        let unowned = try analysis(id: 93, sessionKey: "u", ownerID: nil, createdAt: 30,
                                   frames: [try frame(id: 194, marks: [try mark(id: 194, name: "Knee", raw: 60)])])
        let comparisonUnowned = AngleTrendSeriesBuilder.sessionComparison(for: unowned, analyses: [unowned])
        XCTAssertEqual(comparisonUnowned.deltas.count, 1)
        XCTAssertNil(comparisonUnowned.deltas[0].previous)

        // No measurable readings -> empty deltas, no crash.
        let badValid = try analysis(
            id: 95, sessionKey: "invalid", ownerID: owner, createdAt: 41,
            frames: [try frame(id: 196, marks: [try mark(id: 196, name: "Bad", raw: 60)])]
        )
        let invalid = try decodedWithCorruptedMarks(badValid, names: ["Bad"])
        let comparisonInvalid = AngleTrendSeriesBuilder.sessionComparison(for: invalid, analyses: [invalid])
        XCTAssertTrue(comparisonInvalid.deltas.isEmpty)
        XCTAssertFalse(comparisonInvalid.isFirstSession)
    }

    func testLegacyTemplateAliasesCanonicalizeIntoOneSeries() throws {
        let owner = fixedUUID(1)
        let legacyKnee = try analysis(
            id: 110, sessionKey: "legacy-knee", ownerID: owner, createdAt: 10,
            frames: [try frame(id: 210, marks: [try mark(id: 310, name: "Knee", raw: 60)])],
            templateKey: "kneeFlexion"
        )
        let currentKnee = try analysis(
            id: 111, sessionKey: "current-knee", ownerID: owner, createdAt: 20,
            frames: [try frame(id: 211, marks: [try mark(id: 311, name: "Knee", raw: 120)])],
            templateKey: "knee_flexion"
        )
        let legacyDirect = try analysis(
            id: 112, sessionKey: "legacy-direct", ownerID: owner, createdAt: 30,
            frames: [try frame(id: 212, marks: [try mark(id: 312, name: "Knee", raw: 60)])],
            templateKey: "direct"
        )
        let currentFree = try analysis(
            id: 113, sessionKey: "current-free", ownerID: owner, createdAt: 40,
            frames: [try frame(id: 213, marks: [try mark(id: 313, name: "Knee", raw: 120)])],
            templateKey: "free"
        )
        let catalog = AngleTemplateCatalog()
        XCTAssertEqual(catalog.resolve(analysis: legacyKnee), .builtIn(.kneeFlexion))
        XCTAssertEqual(catalog.resolve(analysis: legacyDirect), .builtIn(.free))

        let report = AngleTrendSeriesBuilder.build(from: [currentKnee, legacyKnee, currentFree, legacyDirect])
        let knee = report.series.filter { $0.key.templateKey == "knee_flexion" }
        XCTAssertEqual(knee.count, 1)
        XCTAssertEqual(knee.first?.sessions.count, 2, "kneeFlexion + knee_flexion merge into one series")
        XCTAssertEqual(knee.first?.sessions.map(\.originKey), ["legacy-knee", "current-knee"])
        XCTAssertEqual(rnd(knee.first?.points[1].deltaDisplayDegrees), -60)

        let free = report.series.filter { $0.key.templateKey == "free" && $0.key.side == .left && $0.key.formula == .supplementary180 && $0.key.markKey == "knee" }
        XCTAssertEqual(free.count, 1, "direct + free share canonical free key")
        // One free series is the direct/free pair; the other is? both template keys normalize free.
        XCTAssertEqual(free.first?.sessions.count, 2)
    }

    func testOldRevisionComparisonAfterLaterRevisionChangesSeries() throws {
        let owner = fixedUUID(1)
        // Session 1: knee flexion / left / supplementary / mark Knee.
        let session1 = try analysis(
            id: 120, sessionKey: "s1", ownerID: owner, createdAt: 10,
            frames: [try frame(id: 220, marks: [try mark(id: 320, name: "Knee", raw: 60)])],
            templateKey: "knee_flexion", side: .left, origin: "origin-1"
        )
        // Session 2 revision 1: same series as session 1.
        let rev1 = try analysis(
            id: 121, sessionKey: "s2-r1", ownerID: owner, createdAt: 20, revision: 1,
            frames: [try frame(id: 221, marks: [try mark(id: 321, name: "Knee", raw: 60)])],
            templateKey: "knee_flexion", side: .left, origin: "origin-2"
        )
        // Session 2 revision 2: changed preset/formula (direct), side right,
        // template hip flexion and renamed mark. The origin now collapses into
        // a different series.
        let rev2 = try analysis(
            id: 122, sessionKey: "s2-r2", ownerID: owner, createdAt: 30, revision: 2,
            frames: [try frame(id: 222, marks: [try mark(id: 322, name: "Hip", raw: 60)])],
            templateKey: "hip_flexion", side: .right, preset: .direct,
            formula: .direct, origin: "origin-2"
        )
        let analyses = [session1, rev1, rev2]
        // Displayed old revision compares in its own (old) series against
        // session 1 — not “first session for this series”.
        let comparison = AngleTrendSeriesBuilder.sessionComparison(for: rev1, analyses: analyses)
        XCTAssertEqual(comparison.currentSessionDate, date(20))
        let delta = try XCTUnwrap(comparison.deltas.first)
        XCTAssertEqual(delta.markKey, "knee")
        XCTAssertEqual(rnd(delta.current.displayDegrees), 120)
        XCTAssertEqual(rnd(delta.previous?.displayDegrees), 120)
        XCTAssertEqual(delta.previousSessionDate, date(10))
        XCTAssertEqual(delta.deltaDisplayDegrees, 0)
        XCTAssertFalse(comparison.isFirstSession)

        // The new revision itself is first in its own new series.
        let rev2Comparison = AngleTrendSeriesBuilder.sessionComparison(for: rev2, analyses: analyses)
        XCTAssertNil(rev2Comparison.deltas.first?.previous)
        XCTAssertTrue(rev2Comparison.isFirstSession)
    }

    func testLargeSeriesKeepsAllSessionsAndDeterministicPrevious() throws {
        let owner = fixedUUID(1)
        var analyses: [SavedAngleAnalysis] = []
        for index in 0..<300 {
            analyses.append(try analysis(
                id: 1000 + index, sessionKey: "s-\(index)", ownerID: owner,
                createdAt: TimeInterval(index * 60),
                frames: [try frame(id: 2000 + index, marks: [try mark(id: 3000 + index, name: "Knee", raw: index % 2 == 0 ? 60 : 120)])]
            ))
        }
        let report = AngleTrendSeriesBuilder.build(from: analyses.shuffled())
        let series = try XCTUnwrap(report.series.first)
        XCTAssertEqual(series.sessions.count, 300)
        XCTAssertEqual(series.points.count, 300)
        XCTAssertNil(series.points[0].deltaDisplayDegrees)
        XCTAssertEqual(series.points[1].deltaDisplayDegrees, -60)
        XCTAssertEqual(series.points[2].deltaDisplayDegrees, 60)
        XCTAssertEqual(series.points[299].previous?.sessionDate, series.points[298].session.sessionDate)
    }
}
