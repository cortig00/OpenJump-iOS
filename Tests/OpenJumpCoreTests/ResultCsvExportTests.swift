import XCTest
@testable import OpenJumpCore

final class ResultCsvExportTests: XCTestCase {
    private func fixedUUID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!
    }

    private var validSHA: String { String(repeating: "a", count: 64) }

    private func mark(
        id: Int,
        ordinal: Int,
        name: String,
        a: (Double, Double) = (0, 0),
        b: (Double, Double) = (0, 10),
        c: (Double, Double) = (10, 10)
    ) throws -> SavedAngleMark {
        try SavedAngleMark(
            id: fixedUUID(id),
            ordinal: ordinal,
            name: name,
            colorArgb: 42,
            visible: true,
            pointAX: a.0,
            pointAY: a.1,
            pointBX: b.0,
            pointBY: b.1,
            pointCX: c.0,
            pointCY: c.1
        )
    }

    private func frame(
        id: Int,
        ordinal: Int,
        assignedFrameIndex: Int,
        assignedPtsUs: Int64,
        marks: [SavedAngleMark]
    ) throws -> SavedAngleFrame {
        try SavedAngleFrame(
            id: fixedUUID(id),
            ordinal: ordinal,
            assignedFrameIndex: assignedFrameIndex,
            assignedPtsUs: assignedPtsUs,
            encodedWidth: 1920,
            encodedHeight: 1080,
            presentationWidth: 1000,
            presentationHeight: 1000,
            rotationDegrees: 0,
            geometryVersion: 1,
            imageKey: "\(fixedUUID(100 + id).uuidString.lowercased()).png",
            imageWidth: 1920,
            imageHeight: 1080,
            imageByteCount: 12_345,
            imageSha256: validSHA,
            marks: marks
        )
    }

    private func analysis(
        frames: [SavedAngleFrame],
        readingPreset: AngleClinicalPreset? = nil,
        readingFormula: AngleReadingFormula? = nil
    ) throws -> SavedAngleAnalysis {
        try SavedAngleAnalysis(
            id: fixedUUID(900),
            sessionKey: "angle-session",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            revision: 1,
            frames: frames,
            readingPreset: readingPreset,
            readingFormula: readingFormula
        )
    }

    // MARK: - Jump result CSV

    func testJumpExportEmitsHeaderMetaMetricsAndEvents() throws {
        let metrics = [
            try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 44.13, ordinal: 0),
            try SavedMetric(key: "FLIGHT_TIME_MS", unit: "MILLISECOND", value: 2.0, ordinal: 1),
            try SavedMetric(key: "RSI_MOD", unit: "METER_PER_SECOND", value: 2.34567, ordinal: 2),
        ]
        let events = [
            JumpEventMark(kind: .movementStart, frameIndex: 1, ptsUs: 100_000, previousPtsUs: 0, nextPtsUs: 200_000),
            JumpEventMark(kind: .takeoff, frameIndex: 4, ptsUs: 400_000, previousPtsUs: 300_000, nextPtsUs: 500_000),
            JumpEventMark(kind: .landing, frameIndex: 9, ptsUs: 900_000, previousPtsUs: 800_000, nextPtsUs: nil),
        ]

        let csv = JumpResultCsvExport.write(
            protocolKey: .cmj,
            protocolTitle: "Countermovement Jump",
            athleteName: "Ana",
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000.125),
            notes: "session note",
            metrics: metrics,
            events: events
        )

        let expected =
            "type,key,label,value,unit,ordinal,detail\r\n" +
            "meta,protocol,Countermovement Jump,CMJ,,,\r\n" +
            "meta,athlete,Athlete,Ana,,,\r\n" +
            "meta,recorded_at,Recorded at,2023-11-14T22:13:20.125Z,,,\r\n" +
            "meta,notes,Notes,session note,,,\r\n" +
            "metric,HEIGHT_CM,HEIGHT_CM,44.13,CENTIMETER,0,\r\n" +
            "metric,FLIGHT_TIME_MS,FLIGHT_TIME_MS,2,MILLISECOND,1,\r\n" +
            "metric,RSI_MOD,RSI_MOD,2.3457,METER_PER_SECOND,2,\r\n" +
            "event,MOVEMENT_START,MOVEMENT_START,,,0,frame_index=1;pts_us=100000\r\n" +
            "event,TAKEOFF,TAKEOFF,,,1,frame_index=4;pts_us=400000\r\n" +
            "event,LANDING,LANDING,,,2,frame_index=9;pts_us=900000\r\n"
        XCTAssertEqual(csv, expected)
        XCTAssertTrue(csv.hasSuffix("\r\n"))
    }

    func testJumpExportHandlesNilFieldsAndEmptyCollections() throws {
        let csv = JumpResultCsvExport.write(
            protocolKey: .sj,
            protocolTitle: "Squat Jump",
            athleteName: nil,
            recordedAt: nil,
            notes: nil,
            metrics: [],
            events: []
        )

        let expected =
            "type,key,label,value,unit,ordinal,detail\r\n" +
            "meta,protocol,Squat Jump,SJ,,,\r\n" +
            "meta,athlete,Athlete,,,,\r\n" +
            "meta,recorded_at,Recorded at,,,,\r\n" +
            "meta,notes,Notes,,,,\r\n"
        XCTAssertEqual(csv, expected)
    }

    func testJumpExportEscapesTextCellsAndMetricText() throws {
        let metrics = [
            try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 44.13, ordinal: 0),
            try SavedMetric(key: "CUSTOM,KEY", unit: "unit \"x\"", value: 1.5, ordinal: 1),
        ]

        let csv = JumpResultCsvExport.write(
            protocolKey: .cmj,
            protocolTitle: "Jump, \"test\"",
            athleteName: "Doe, Jane \"JJ\"",
            recordedAt: Date(timeIntervalSince1970: 0),
            notes: "line1\nline2, \"quoted\"",
            metrics: metrics,
            events: []
        )

        let expected =
            "type,key,label,value,unit,ordinal,detail\r\n" +
            "meta,protocol,\"Jump, \"\"test\"\"\",CMJ,,,\r\n" +
            "meta,athlete,Athlete,\"Doe, Jane \"\"JJ\"\"\",,,\r\n" +
            "meta,recorded_at,Recorded at,1970-01-01T00:00:00.000Z,,,\r\n" +
            "meta,notes,Notes,\"line1\nline2, \"\"quoted\"\"\",,,\r\n" +
            "metric,HEIGHT_CM,HEIGHT_CM,44.13,CENTIMETER,0,\r\n" +
            "metric,\"CUSTOM,KEY\",\"CUSTOM,KEY\",1.5,\"unit \"\"x\"\"\",1,\r\n"
        XCTAssertEqual(csv, expected)
    }

    func testJumpExportFormatsMetricValuesWithPosixDotAndNoGrouping() throws {
        let values: [(Double, String)] = [
            (44.13, "44.13"),
            (2.0, "2"),
            (12.34567, "12.3457"),
            (0.00004, "0"),
            (1_000_000.0, "1000000"),
            (-3.5, "-3.5"),
            (0.5, "0.5"),
        ]
        let metrics = try values.enumerated().map { index, pair in
            try SavedMetric(key: "M\(index)", unit: "U", value: pair.0, ordinal: index)
        }

        let csv = JumpResultCsvExport.write(
            protocolKey: .sj,
            protocolTitle: "Squat Jump",
            athleteName: "Ana",
            recordedAt: nil,
            notes: nil,
            metrics: metrics,
            events: []
        )

        let rows = csv.components(separatedBy: "\r\n")
        // Header + 4 meta rows + one metric row per value + trailing empty split.
        XCTAssertEqual(rows.count, 1 + 4 + values.count + 1)
        XCTAssertEqual(rows.last, "")
        for (index, pair) in values.enumerated() {
            XCTAssertEqual(rows[5 + index], "metric,M\(index),M\(index),\(pair.1),U,\(index),")
        }
    }

    func testJumpExportPreservesProvidedMetricAndEventOrder() throws {
        let metrics = [
            try SavedMetric(key: "SECOND", unit: "U", value: 2, ordinal: 2),
            try SavedMetric(key: "FIRST", unit: "U", value: 1, ordinal: 0),
        ]
        let events = [
            JumpEventMark(kind: .landing, frameIndex: 9, ptsUs: 900, previousPtsUs: nil, nextPtsUs: nil),
            JumpEventMark(kind: .movementStart, frameIndex: 1, ptsUs: 100, previousPtsUs: nil, nextPtsUs: nil),
        ]

        let csv = JumpResultCsvExport.write(
            protocolKey: .cmj,
            protocolTitle: "Jump",
            athleteName: nil,
            recordedAt: nil,
            notes: nil,
            metrics: metrics,
            events: events
        )

        let rows = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(rows.count, 1 + 4 + 2 + 2 + 1)
        XCTAssertEqual(rows[5], "metric,SECOND,SECOND,2,U,2,")
        XCTAssertEqual(rows[6], "metric,FIRST,FIRST,1,U,0,")
        XCTAssertEqual(rows[7], "event,LANDING,LANDING,,,0,frame_index=9;pts_us=900")
        XCTAssertEqual(rows[8], "event,MOVEMENT_START,MOVEMENT_START,,,1,frame_index=1;pts_us=100")
    }

    // MARK: - Angle result CSV

    func testAngleExportEmitsRowsInFrameAndMarkOrdinalOrder() throws {
        // Frame 0 has two marks supplied out of order: 90 degrees at integer
        // pixels and 45 degrees with a comma/quote in the name.
        let frame0Mark1 = try mark(
            id: 2, ordinal: 1, name: "Knee, \"flexion\"",
            a: (0, 0), b: (0, 10), c: (10, 0)
        )
        let frame0Mark0 = try mark(
            id: 1, ordinal: 0, name: "Angle A",
            a: (0, 0), b: (0, 10), c: (10, 10)
        )
        let frame0 = try frame(
            id: 1, ordinal: 0, assignedFrameIndex: 42, assignedPtsUs: 1_000_000,
            marks: [frame0Mark1, frame0Mark0]
        )
        // Frame 1 checks coordinate rounding to at most two decimals.
        let frame1Mark0 = try mark(
            id: 3, ordinal: 0, name: "Ankle",
            a: (0.333, 0.5), b: (0.333, 10.5), c: (10.333, 10.5)
        )
        let frame1 = try frame(
            id: 2, ordinal: 1, assignedFrameIndex: 43, assignedPtsUs: 1_033_333,
            marks: [frame1Mark0]
        )
        // Pass frames out of order: the export orders them by frame ordinal.
        let saved = try analysis(frames: [frame1, frame0])

        let csv = AngleResultCsvExport.write(
            analysis: saved,
            athleteName: "Ana",
            locale: Locale(identifier: "en_US_POSIX")
        )

        let expected =
            "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula\r\n" +
            "0,42,1000000,Angle A,90,0,0,0,10,10,10,direct,DIRECT\r\n" +
            "0,42,1000000,\"Knee, \"\"flexion\"\"\",45,0,0,0,10,10,0,direct,DIRECT\r\n" +
            "1,43,1033333,Ankle,90,0.33,0.5,0.33,10.5,10.33,10.5,direct,DIRECT\r\n"
        XCTAssertEqual(csv, expected)
        XCTAssertTrue(csv.hasSuffix("\r\n"))
    }

    func testAngleExportUsesPosixDecimalSeparatorRegardlessOfLocale() throws {
        // BA=(0,10), BC=(10,7.5) -> 53.1301... degrees -> 53.1 with POSIX dot.
        let mark = try mark(
            id: 1, ordinal: 0, name: "Angulo",
            a: (0, 10), b: (0, 0), c: (10, 7.5)
        )
        let frame = try frame(
            id: 1, ordinal: 0, assignedFrameIndex: 17, assignedPtsUs: 123_456,
            marks: [mark]
        )
        let saved = try analysis(frames: [frame])

        let csv = AngleResultCsvExport.write(
            analysis: saved,
            athleteName: "Ana",
            locale: Locale(identifier: "es_ES")
        )

        let expected =
            "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula\r\n" +
            "0,17,123456,Angulo,53.1,0,10,0,0,10,7.5,direct,DIRECT\r\n"
        XCTAssertEqual(csv, expected)
    }

    func testAngleExportEmitsNoRowForFrameWithoutMarks() throws {
        let emptyFrame = try frame(
            id: 1, ordinal: 0, assignedFrameIndex: 10, assignedPtsUs: 111, marks: []
        )
        let markedFrame = try frame(
            id: 2, ordinal: 1, assignedFrameIndex: 11, assignedPtsUs: 222,
            marks: [try mark(id: 2, ordinal: 0, name: "Hip")]
        )
        let saved = try analysis(frames: [emptyFrame, markedFrame])

        let csv = AngleResultCsvExport.write(
            analysis: saved,
            athleteName: nil,
            locale: Locale(identifier: "en_US_POSIX")
        )

        let expected =
            "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula\r\n" +
            "1,11,222,Hip,90,0,0,0,10,10,10,direct,DIRECT\r\n"
        XCTAssertEqual(csv, expected)
    }

    func testAngleExportSkipsUnmeasurableDecodedMark() throws {
        let valid = try mark(id: 1, ordinal: 0, name: "Valid")
        let broken = try mark(id: 2, ordinal: 1, name: "Broken")
        let frame = try frame(
            id: 1, ordinal: 0, assignedFrameIndex: 7, assignedPtsUs: 777,
            marks: [valid, broken]
        )
        let saved = try analysis(frames: [frame])

        // Corrupt the second mark so B coincides with A (unmeasurable). The
        // Codable persistence shape lets defensive exports face such data.
        let encoded = try JSONEncoder().encode(saved)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var frames = try XCTUnwrap(root["frames"] as? [[String: Any]])
        var marks = try XCTUnwrap(frames[0]["marks"] as? [[String: Any]])
        marks[1]["pointBX"] = marks[1]["pointAX"]
        marks[1]["pointBY"] = marks[1]["pointAY"]
        frames[0]["marks"] = marks
        root["frames"] = frames
        let corrupted = try JSONSerialization.data(withJSONObject: root)
        let decoded = try JSONDecoder().decode(SavedAngleAnalysis.self, from: corrupted)

        let csv = AngleResultCsvExport.write(
            analysis: decoded,
            athleteName: nil,
            locale: Locale(identifier: "en_US_POSIX")
        )

        let expected =
            "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula\r\n" +
            "0,7,777,Valid,90,0,0,0,10,10,10,direct,DIRECT\r\n"
        XCTAssertEqual(csv, expected)
    }

    func testAngleExportUsesClinicalFormulaAndIdentifiesIt() throws {
        // Raw interior angle is 53.1301...°; knee flexion reports the supplement.
        let mark = try mark(
            id: 1, ordinal: 0, name: "Knee",
            a: (0, 10), b: (0, 0), c: (10, 7.5)
        )
        let frame = try frame(
            id: 1, ordinal: 0, assignedFrameIndex: 17, assignedPtsUs: 123_456,
            marks: [mark]
        )
        let saved = try analysis(
            frames: [frame],
            readingPreset: .kneeFlexion,
            readingFormula: .supplementary180
        )
        let csv = AngleResultCsvExport.write(
            analysis: saved,
            athleteName: "Ana",
            locale: Locale(identifier: "es_ES")
        )
        let expected =
            "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula\r\n" +
            "0,17,123456,Knee,126.9,0,10,0,0,10,7.5,kneeFlexion,SUPPLEMENTARY_180\r\n"
        XCTAssertEqual(csv, expected)
    }

    func testAngleExportDoesNotFabricateDirectPresetForFormulaOnlyRecord() throws {
        let mark = try mark(
            id: 1, ordinal: 0, name: "Ankle",
            a: (0, 10), b: (0, 0), c: (10, 7.5)
        )
        let frame = try frame(
            id: 1, ordinal: 0, assignedFrameIndex: 17, assignedPtsUs: 123_456,
            marks: [mark]
        )
        let saved = try analysis(frames: [frame], readingFormula: .deficitBelow90)
        let csv = AngleResultCsvExport.write(
            analysis: saved,
            athleteName: "Ana",
            locale: Locale(identifier: "en_US")
        )
        let expected =
            "frame_ordinal,assigned_frame_index,pts_us,angle_name,degrees,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y,reading_preset,reading_formula\r\n" +
            "0,17,123456,Ankle,36.9,0,10,0,0,10,7.5,,DEFICIT_BELOW_90\r\n"
        XCTAssertEqual(csv, expected)
    }

    // MARK: - Coach CSV exports

    func testTestingSessionAndComparisonCsvExportsHardenFormulasAndUseCRLF() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let anaID = UUID()
        let session = try TestingSession(
            groupID: UUID(),
            groupNameSnapshot: "=GroupA",
            protocolKey: .cmj,
            targetAttempts: 2,
            status: .completed,
            currentOrdinal: 0,
            createdAt: now,
            updatedAt: now,
            completedAt: now
        )
        let p = TestingParticipantProgress(
            participant: try TestingParticipant(sessionID: session.id, athleteID: anaID, ordinal: 0),
            athleteName: "=Ana",
            completedAttempts: 1,
            targetAttempts: 2
        )
        let m = try SavedMeasurement(
            sessionKey: "csv-test-1",
            ownerID: anaID,
            protocolKey: .cmj,
            recordedAt: now,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 42.125, ordinal: 0)]
        )
        let analytics = TestingSessionAnalytics.build(session: session, progress: [p], measurements: [m])
        let testingCsv = TestingSessionCsvExport.write(session: session, analytics: analytics, protocolTitle: "CMJ")
        XCTAssertTrue(testingCsv.hasSuffix("\r\n"))
        let testingLines = testingCsv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(testingLines.count, 2)
        XCTAssertTrue(testingLines[1].contains("'=Ana"))
        XCTAssertTrue(testingLines[1].contains("'=GroupA"))
        XCTAssertTrue(testingLines[1].contains("42.125"))

        let athlete = try Athlete(id: anaID, name: "@Bob")
        let row = AthleteComparisonRow(
            athlete: athlete,
            stats: AthleteComparisonStats(count: 3, recent: 40.5, best: 44.25, average: 42.0, coefficientOfVariationPercent: 4.5)
        )
        let compCsv = ComparisonCsvExport.write(
            seriesTitle: "CMJ", unit: "cm", periodLabel: "All", sortLabel: "Best", rows: [row]
        )
        XCTAssertTrue(compCsv.hasSuffix("\r\n"))
        let compLines = compCsv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(compLines.count, 2)
        XCTAssertTrue(compLines[1].contains("'@Bob"))
        XCTAssertTrue(compLines[1].contains("44.25"))
        XCTAssertTrue(compLines[1].contains("4.5"))
    }

    // MARK: - Mobility & FVP result CSV

    func testMobilityResultCsvExportEmitsMetaReadingsAsymmetryAndHardensFormulas() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let eval = SavedMobilityEvaluation(
            ownerID: fixedUUID(1),
            createdAt: now,
            readings: [
                MobilityReading(test: .ankleLunge, left: 10.0, right: 8.0),
                MobilityReading(test: .hipFlexion, left: 120.5, right: nil),
            ],
            notes: "=SUM(A1)"
        )
        let csv = MobilityResultCsvExport.write(evaluation: eval, athleteName: "=Ana")
        XCTAssertTrue(csv.hasSuffix("\r\n"))
        let rows = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(rows.count, 1 + 3 + 2)
        XCTAssertEqual(rows[0], "type,key,label,left,right,unit,asymmetry_percent,detail")
        XCTAssertTrue(rows[1].contains("'=Ana"))
        XCTAssertTrue(rows[3].contains("'=SUM(A1)"))
        XCTAssertEqual(rows[4], "reading,ANKLE_LUNGE,ANKLE_LUNGE,10,8,cm,20,region=ANKLE")
        XCTAssertEqual(rows[5], "reading,HIP_FLEXION,HIP_FLEXION,120.5,,deg,,region=HIP")
    }

    func testFvpResultCsvExportEmitsMetaMetricsAndConditions() throws {
        let c1 = FvpConditionDraft(
            conditionKey: "load-0kg",
            addedLoadKg: 0,
            pushOffM: 0.40,
            attempts: [FvpAttemptDraft(heightM: 0.36, method: .manual, sourceFps: nil)]
        )
        let c2 = FvpConditionDraft(
            conditionKey: "load-20kg",
            addedLoadKg: 20,
            pushOffM: 0.40,
            attempts: [FvpAttemptDraft(heightM: 0.25, method: .manual, sourceFps: nil)]
        )
        let series = FvpSeriesInput(
            fvpProtocol: .sj,
            bodyMassKg: 75,
            pushOffMode: .common,
            commonPushOffM: 0.40,
            conditions: [c1, c2]
        )
        let inputs = try XCTUnwrap(series.selectedConditionInputs())
        let pts = try inputs.map { try $0.toPoint() }
        let evalResult = try fvpEvaluate(
            evaluationID: "csv-fvp",
            fvpProtocol: .sj,
            bodyMassKg: 75,
            points: pts,
            sourceFps: 120
        )
        let assessment = try SavedFvpAssessment.make(
            sessionKey: "csv-fvp",
            ownerID: fixedUUID(1),
            series: series,
            result: evalResult,
            bodyMassSource: .profile,
            pushOffSource: .manual,
            sourceFps: 120,
            notes: "+note",
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let csv = FvpResultCsvExport.write(assessment: assessment, athleteName: "@Coach")
        XCTAssertTrue(csv.hasSuffix("\r\n"))
        let rows = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(rows[0], "type,key,label,value,unit,detail")
        XCTAssertTrue(rows.contains { $0.contains("meta,athlete,Athlete,'@Coach") })
        XCTAssertTrue(rows.contains { $0.contains("meta,notes,Notes,'+note") })
        XCTAssertTrue(rows.contains { $0.hasPrefix("metric,f0,F0,") })
        XCTAssertTrue(rows.contains { $0.hasPrefix("metric,pmax,Pmax,") })
        XCTAssertTrue(rows.contains { $0.hasPrefix("metric,sfv_opt,Sfv optimal,") })
        XCTAssertTrue(rows.contains { $0.hasPrefix("metric,fv_imbalance_percent,FV imbalance,") })
        XCTAssertTrue(rows.contains { $0.hasPrefix("condition,load-0kg,load_1,0,kg,") })
        XCTAssertTrue(rows.contains { $0.hasPrefix("condition,load-20kg,load_2,20,kg,") })
    }
}
