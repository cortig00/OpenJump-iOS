import XCTest
@testable import OpenJumpCore

/// Port of Android `ComparisonStateTest` helpers onto the Swift comparison
/// model. Statistics, coverage, ranking and series identity must stay
/// consistent with PersonalRecords/Progress/Encoder history.
final class ComparisonTests: XCTestCase {
    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func athlete(_ n: Int, name: String? = nil, archived: Bool = false) throws -> Athlete {
        try Athlete(
            id: uuid(n),
            name: name ?? "Athlete \(n)",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(n)),
            archivedAt: archived ? Date(timeIntervalSince1970: 1_800_000_000) : nil
        )
    }

    private func measurement(
        id: Int,
        value: Double,
        protocolKey: SavedProtocol = .cmj,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        date: Double? = nil,
        metricKey: String? = nil,
        metricUnit: String? = nil
    ) throws -> SavedMeasurement {
        let key = metricKey ?? (protocolKey == .dropJump ? "RSI"
            : protocolKey == .horizontal ? "DISTANCE_M" : "HEIGHT_CM")
        let unit = metricUnit ?? (protocolKey == .dropJump ? "METER_PER_SECOND"
            : protocolKey == .horizontal ? "METER" : "CENTIMETER")
        return try SavedMeasurement(
            id: uuid(id),
            sessionKey: "comparison-\(id)",
            ownerID: nil,
            protocolKey: protocolKey,
            side: side,
            dropHeightCm: dropHeightCm,
            recordedAt: Date(timeIntervalSince1970: date ?? Double(id)),
            metrics: [try SavedMetric(key: key, unit: unit, value: value, ordinal: 0)]
        )
    }

    private func encoderRecord(
        id: Int,
        exercise: EncoderExercise = .squat,
        loadKg: Double,
        bestMcv: Double = 0.8,
        date: Double? = nil
    ) -> EncoderComparisonRecord {
        EncoderComparisonRecord(
            sessionID: uuid(id),
            exercise: exercise,
            loadKg: loadKg,
            bestMcvMps: bestMcv,
            date: Date(timeIntervalSince1970: date ?? Double(id))
        )
    }

    private func jumpSeries(
        _ protocolKey: SavedProtocol = .cmj,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        unit: String? = nil
    ) -> ComparisonSeries {
        let inferredUnit: String
        switch protocolKey {
        case .dropJump: inferredUnit = "METER_PER_SECOND"
        case .horizontal: inferredUnit = "METER"
        default: inferredUnit = "CENTIMETER"
        }
        return .jump(protocolKey: protocolKey, side: side, dropHeightCm: dropHeightCm,
                     unit: unit ?? inferredUnit)
    }

    // MARK: - Selection and identity

    func testSelectionAllowsTwoToFourAndRejectsFifth() {
        var selected = Set<UUID>()
        selected = AthleteComparison.selectionAfterToggle(selected, id: uuid(1))
        XCTAssertEqual(selected, [uuid(1)])
        XCTAssertFalse(AthleteComparison.canStart(selectedIDs: selected))

        selected = AthleteComparison.selectionAfterToggle(selected, id: uuid(2))
        XCTAssertTrue(AthleteComparison.canStart(selectedIDs: selected))
        selected = AthleteComparison.selectionAfterToggle(selected, id: uuid(3))
        selected = AthleteComparison.selectionAfterToggle(selected, id: uuid(4))
        XCTAssertEqual(selected.count, 4)
        XCTAssertTrue(AthleteComparison.canStart(selectedIDs: selected))

        XCTAssertEqual(
            AthleteComparison.selectionAfterToggle(selected, id: uuid(5)),
            selected
        )
        XCTAssertEqual(
            AthleteComparison.selectionAfterToggle(selected, id: uuid(3)),
            [uuid(1), uuid(2), uuid(4)]
        )
        XCTAssertFalse(AthleteComparison.canStart(selectedIDs: selected.union([uuid(5)])))
    }

    func testKeysAreDisjointAndSeriesIdentityUsesExactLoadAndCondition() {
        let jump = jumpSeries(.cmj)
        let encoder = ComparisonSeries.encoder(exercise: .squat, loadKg: 60)
        XCTAssertNotEqual(jump.key, encoder.key)
        XCTAssertNotEqual(
            ComparisonSeries.encoder(exercise: .squat, loadKg: 60).key,
            ComparisonSeries.encoder(exercise: .squat, loadKg: 60.0000005).key
        )
        XCTAssertNotEqual(
            jumpSeries(.dropJump, dropHeightCm: 30).key,
            jumpSeries(.dropJump, dropHeightCm: 40).key
        )
        XCTAssertNotEqual(
            jumpSeries(.unilateral, side: "LEFT").key,
            jumpSeries(.unilateral, side: "RIGHT").key
        )
        // A unit change is a different condition, as in Android.
        XCTAssertNotEqual(
            jumpSeries(.cmj, unit: "CENTIMETER").key,
            jumpSeries(.cmj, unit: "METER").key
        )
    }

    func testSelectedAthletesFollowRosterOrder() throws {
        let roster = [try athlete(3), try athlete(1), try athlete(2)]
        XCTAssertEqual(
            AthleteComparison.selectedAthletes(roster, selectedIDs: [uuid(2), uuid(3)]).map(\.id),
            [uuid(3), uuid(2)]
        )
    }

    // MARK: - Coverage and ranking

    func testCoverageRetainsRowsButRankingUsesOnlyRowsWithData() throws {
        let athletes = try (1...4).map { try athlete($0) }
        let stats = AthleteComparisonStats(count: 2, recent: 20, best: 22, average: 21)
        let rows = athletes.enumerated().map { index, athlete in
            AthleteComparisonRow(athlete: athlete, stats: index < 3 ? stats : nil)
        }
        XCTAssertEqual(AthleteComparison.coverage(rows: rows), .partial)
        XCTAssertEqual(AthleteComparison.dataRows(rows: rows).count, 3)
        XCTAssertEqual(
            AthleteComparison.coverage(rows: rows.map { AthleteComparisonRow(athlete: $0.athlete, stats: nil) }),
            .none
        )
        XCTAssertEqual(
            AthleteComparison.coverage(rows: rows.map { AthleteComparisonRow(athlete: $0.athlete, stats: stats) }),
            .complete
        )
    }

    func testRankingUsesBestDescendingThenNameAndPutsNoDataLast() throws {
        let rows = [
            AthleteComparisonRow(
                athlete: try athlete(3, name: "Zoe"),
                stats: AthleteComparisonStats(count: 2, recent: 9, best: 20, average: 14.5)
            ),
            AthleteComparisonRow(
                athlete: try athlete(1, name: "Ana"),
                stats: AthleteComparisonStats(count: 3, recent: 18, best: 20, average: 19)
            ),
            AthleteComparisonRow(athlete: try athlete(2, name: "No data"), stats: nil),
        ]
        XCTAssertEqual(
            AthleteComparison.rankRows(rows: rows).map(\.athlete.id),
            [uuid(1), uuid(3), uuid(2)]
        )
    }

    func testAllNoDataRowsRemainAvailable() throws {
        let rows = [
            AthleteComparisonRow(athlete: try athlete(1), stats: nil),
            AthleteComparisonRow(
                athlete: try athlete(2),
                stats: AthleteComparisonStats(count: 0)
            ),
        ]
        XCTAssertEqual(AthleteComparison.coverage(rows: rows), .none)
        XCTAssertEqual(
            AthleteComparison.rankRows(rows: rows).map(\.athlete.id),
            [uuid(1), uuid(2)]
        )
    }

    // MARK: - Series options and jump stats

    func testSeriesOptionsUseUnionAndDeduplicateJumpIdentity() throws {
        let left = try measurement(id: 1, value: 30, protocolKey: .unilateral, side: "LEFT")
        let sameLeft = try measurement(id: 2, value: 31, protocolKey: .unilateral, side: "LEFT")
        let right = try measurement(id: 3, value: 28, protocolKey: .unilateral, side: "RIGHT")
        let bilateral = try measurement(
            id: 4, value: 10, protocolKey: .asymmetry,
            metricKey: "ASYMMETRY_PERCENT", metricUnit: "PERCENT"
        )
        let squat = encoderRecord(id: 5, loadKg: 60)
        let inputs = [
            AthleteComparisonData(measurements: [left], encoderRecords: []),
            AthleteComparisonData(measurements: [sameLeft, right, bilateral], encoderRecords: [squat]),
            AthleteComparisonData(measurements: [], encoderRecords: []),
        ]
        let options = AthleteComparison.seriesOptions(inputs)
        XCTAssertEqual(options.count, 3)
        XCTAssertFalse(options.contains { option in
            if case .jump(let protocolKey, _, _, _) = option { return protocolKey == .asymmetry }
            return false
        })
        XCTAssertEqual(
            Set(options.compactMap { option -> String? in
                if case .jump(let protocolKey, let side, _, _) = option,
                   protocolKey == .unilateral { return side }
                return nil
            }),
            ["LEFT", "RIGHT"]
        )
        XCTAssertTrue(options.contains(ComparisonSeries.encoder(exercise: .squat, loadKg: 60)))
    }

    func testJumpOptionsAndStatsUseExactConditions() throws {
        let candidates = [
            try measurement(id: 1, value: 1.8, protocolKey: .dropJump, dropHeightCm: 30),
            try measurement(id: 2, value: 2.5, protocolKey: .dropJump, dropHeightCm: 40),
            try measurement(id: 3, value: 20, protocolKey: .unilateral, side: "LEFT"),
            try measurement(id: 4, value: 25, protocolKey: .unilateral, side: "LEFT", date: 40),
            try measurement(id: 5, value: 18, protocolKey: .unilateral, side: "RIGHT", date: 40),
            try measurement(id: 6, value: -2.0, protocolKey: .dropJump, dropHeightCm: 30),
            try measurement(id: 7, value: 30, protocolKey: .unilateral),
        ]
        let options = AthleteComparison.seriesOptions([
            AthleteComparisonData(measurements: candidates, encoderRecords: [])
        ])
        let jumps = options.filter { option in
            if case .jump = option { return true }
            return false
        }
        XCTAssertEqual(jumps.count, 4)
        let box30 = try XCTUnwrap(options.first { option in
            if case .jump(.dropJump, nil, let drop, _) = option { return drop == 30 }
            return false
        })
        XCTAssertEqual(AthleteComparison.jumpStats(measurements: candidates, series: box30).best, 1.8)
        let box40 = try XCTUnwrap(options.first { option in
            if case .jump(.dropJump, nil, let drop, _) = option { return drop == 40 }
            return false
        })
        XCTAssertEqual(AthleteComparison.jumpStats(measurements: candidates, series: box40).best, 2.5)
        let left = try XCTUnwrap(options.first { option in
            if case .jump(.unilateral, "LEFT", _, _) = option { return true }
            return false
        })
        let stats = AthleteComparison.jumpStats(measurements: candidates, series: left)
        XCTAssertEqual(stats.count, 2)
        XCTAssertEqual(stats.best, 25)
        XCTAssertEqual(stats.recent, 25)
        XCTAssertEqual(stats.average, 22.5)
        let right = try XCTUnwrap(options.first { option in
            if case .jump(.unilateral, "RIGHT", _, _) = option { return true }
            return false
        })
        XCTAssertEqual(AthleteComparison.jumpStats(measurements: candidates, series: right).count, 1)
    }

    func testJumpCoefficientOfVariationIsConditionScoped() throws {
        let left = [
            try measurement(id: 1, value: 9, protocolKey: .unilateral, side: "LEFT", date: 10),
            try measurement(id: 2, value: 10, protocolKey: .unilateral, side: "LEFT", date: 20),
            try measurement(id: 3, value: 11, protocolKey: .unilateral, side: "LEFT", date: 30),
            try measurement(id: 4, value: 12, protocolKey: .unilateral, side: "LEFT", date: 40),
        ]
        let right = [
            try measurement(id: 5, value: 20, protocolKey: .unilateral, side: "RIGHT", date: 50),
            try measurement(id: 6, value: 30, protocolKey: .unilateral, side: "RIGHT", date: 60),
        ]
        let leftStats = AthleteComparison.jumpStats(
            measurements: left + right, series: jumpSeries(.unilateral, side: "LEFT")
        )
        XCTAssertEqual(leftStats.count, 4)
        // mean 10.5, sample variance 5/3; independent oracle.
        XCTAssertEqual(
            leftStats.coefficientOfVariationPercent ?? .nan,
            (5.0 / 3.0).squareRoot() / 10.5 * 100.0,
            accuracy: 1e-9
        )
        let rightStats = AthleteComparison.jumpStats(
            measurements: left + right, series: jumpSeries(.unilateral, side: "RIGHT")
        )
        XCTAssertEqual(rightStats.count, 2)
        XCTAssertEqual(
            rightStats.coefficientOfVariationPercent ?? .nan,
            28.284271247461902,
            accuracy: 1e-9
        )
    }

    func testJumpCoefficientUsesFullHistory() throws {
        let candidates = try (1...60).map { id in
            try measurement(
                id: id,
                value: id == 1 ? 45.0 : 30.0 + Double(id % 3),
                protocolKey: .cmj,
                date: Double(id)
            )
        }
        let stats = AthleteComparison.jumpStats(
            measurements: candidates, series: jumpSeries(.cmj)
        )
        XCTAssertEqual(stats.count, 60)
        let expected = SeriesVariabilityCalculator.compute(
            values: candidates.compactMap { measurement in
                PersonalRecords.eligiblePrimary(for: measurement)?.metric.value
            }
        )?.coefficientOfVariationPercent
        XCTAssertEqual(stats.coefficientOfVariationPercent, expected)
    }

    // MARK: - Encoder series

    func testEncoderOptionsKeepLoadsSeparateAndCollapseEquivalentRepresentations() {
        let options = AthleteComparison.seriesOptions([
            AthleteComparisonData(measurements: [], encoderRecords: [
                encoderRecord(id: 3, loadKg: 100),
                encoderRecord(id: 2, loadKg: 60.0000005),
            ]),
            AthleteComparisonData(measurements: [], encoderRecords: [
                encoderRecord(id: 1, loadKg: 60),
                encoderRecord(id: 4, exercise: .benchPress, loadKg: 60),
            ]),
        ]).compactMap { option -> ComparisonSeries? in
            if case .encoder = option { return option }
            return nil
        }
        XCTAssertEqual(options.count, 3)
        XCTAssertTrue(options.contains(ComparisonSeries.encoder(exercise: .benchPress, loadKg: 60)))
        XCTAssertTrue(options.contains(ComparisonSeries.encoder(exercise: .squat, loadKg: 60)))
        XCTAssertTrue(options.contains(ComparisonSeries.encoder(exercise: .squat, loadKg: 100)))
    }

    func testEncoderOptionsUseNonOverlappingGlobalLoadRepresentatives() {
        let options = AthleteComparison.seriesOptions([
            AthleteComparisonData(measurements: [], encoderRecords: [
                encoderRecord(id: 1, loadKg: 60.0000018, bestMcv: 0.1, date: 30),
                encoderRecord(id: 2, loadKg: 60.0000009, bestMcv: 0.9, date: 20),
                encoderRecord(id: 3, loadKg: 60.0, bestMcv: 0.2, date: 10),
            ])
        ]).compactMap { option -> Double? in
            if case .encoder(.squat, let load) = option { return load }
            return nil
        }
        XCTAssertEqual(options, [60.0, 60.0000018])
    }

    func testEncoderStatsUseFullClusterHistoryAndAnchor() {
        let records = [
            encoderRecord(id: 1, loadKg: 60.0, bestMcv: 0.8, date: 10),
            encoderRecord(id: 2, loadKg: 60.0000005, bestMcv: 1.0, date: 20),
            encoderRecord(id: 3, loadKg: 62.0, bestMcv: 0.7, date: 30),
            encoderRecord(id: 4, loadKg: 60.0, bestMcv: 0.6, date: 5),
        ]
        let stats = AthleteComparison.encoderStats(records: records, exercise: .squat, loadKg: 60)
        XCTAssertEqual(stats.count, 3)
        XCTAssertEqual(stats.recent, 1.0)
        XCTAssertEqual(stats.best, 1.0)
        XCTAssertEqual(stats.average ?? .nan, 0.8, accuracy: 1e-12)
        XCTAssertEqual(stats.recentID, uuid(2))
        let expectedCV = SeriesVariabilityCalculator.compute(values: [0.8, 1.0, 0.6])!
            .coefficientOfVariationPercent
        XCTAssertEqual(stats.coefficientOfVariationPercent, expectedCV)
        // Selecting the floating representation resolves to the same cluster anchor.
        let resolved = AthleteComparison.encoderStats(
            records: records, exercise: .squat, loadKg: 60.0000005
        )
        XCTAssertEqual(resolved.count, 3)
        XCTAssertEqual(
            AthleteComparison.encoderClusterAnchorLoad(
                records: records, exercise: .squat, loadKg: 60.0000005
            ),
            60.0
        )
    }

    func testEncoderStatsIgnoreOtherExercisesAndMissingLoads() {
        let records = [
            encoderRecord(id: 1, exercise: .squat, loadKg: 60, bestMcv: 0.8),
            encoderRecord(id: 2, exercise: .benchPress, loadKg: 60, bestMcv: 0.9),
        ]
        let stats = AthleteComparison.encoderStats(records: records, exercise: .squat, loadKg: 60)
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats.best, 0.8)
        XCTAssertNil(stats.coefficientOfVariationPercent)
    }

    // MARK: - Store projection

    func testEncoderComparisonRecordsProjectOnlyValidSessionsByOwner() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-comparison-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let bob = try await store.createAthlete(name: "Bob")

        func session(_ key: String, owner: UUID, load: Double, best: Double?) -> SavedEncoderSession {
            SavedEncoderSession(
                sessionKey: key, ownerID: owner, exercise: .squat, loadKg: load,
                recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
                timingMode: .realTime, slowMotionFactor: 1, repetitions: [], bestMcv: best
            )
        }

        _ = try await store.saveEncoderSession(session("ana-1", owner: ana.id, load: 60, best: 0.8))
        _ = try await store.saveEncoderSession(session("ana-2", owner: ana.id, load: 80, best: nil))
        _ = try await store.saveEncoderSession(session("bob-1", owner: bob.id, load: 60, best: 0.9))

        let anaRecords = try await store.encoderComparisonRecords(ownerID: ana.id)
        XCTAssertEqual(anaRecords.count, 1)
        XCTAssertEqual(anaRecords.first?.loadKg, 60)
        XCTAssertEqual(anaRecords.first?.bestMcvMps, 0.8)
        let all = try await store.encoderComparisonRecords()
        XCTAssertEqual(all.count, 2)
        let bobRecords = try await store.encoderComparisonRecords(ownerID: bob.id)
        XCTAssertEqual(Set(all.map(\.sessionID)),
                       Set([anaRecords[0].sessionID, bobRecords[0].sessionID]))
    }

    // MARK: - Enhanced Coach Comparison APIs

    func testPeriodFilterAndSortByConsistency() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let recent = now.addingTimeInterval(-3 * 86_400)
        let old = now.addingTimeInterval(-45 * 86_400)
        let data = AthleteComparisonData(
            measurements: [
                try measurement(id: 1, value: 40, date: old.timeIntervalSince1970),
                try measurement(id: 2, value: 38, date: recent.timeIntervalSince1970),
            ],
            encoderRecords: [
                encoderRecord(id: 3, loadKg: 60, bestMcv: 0.7, date: old.timeIntervalSince1970),
                encoderRecord(id: 4, loadKg: 60, bestMcv: 0.9, date: recent.timeIntervalSince1970),
            ]
        )
        let last7 = AthleteComparison.filtered(data, period: .last7Days, now: now)
        XCTAssertEqual(last7.measurements.count, 1)
        XCTAssertEqual(last7.encoderRecords.count, 1)
        let last90 = AthleteComparison.filtered(data, period: .last90Days, now: now)
        XCTAssertEqual(last90.measurements.count, 2)

        let consistent = AthleteComparisonRow(
            athlete: try athlete(1, name: "Consistent"),
            stats: AthleteComparisonStats(count: 3, recent: 30, best: 31, average: 30.5, coefficientOfVariationPercent: 2.0)
        )
        let variable = AthleteComparisonRow(
            athlete: try athlete(2, name: "Variable"),
            stats: AthleteComparisonStats(count: 3, recent: 35, best: 45, average: 38, coefficientOfVariationPercent: 12.0)
        )
        let singleAttempt = AthleteComparisonRow(
            athlete: try athlete(3, name: "Single"),
            stats: AthleteComparisonStats(count: 1, recent: 50, best: 50, average: 50, coefficientOfVariationPercent: nil)
        )
        let ranked = AthleteComparison.rankRows(rows: [singleAttempt, variable, consistent], by: .consistency)
        XCTAssertEqual(ranked.map(\.athlete.name), ["Consistent", "Variable", "Single"])
    }

    func testSimilarEncoderLoadToleranceFvpMobilityTrendAndDelta() throws {
        let records = [
            encoderRecord(id: 1, loadKg: 80.0, bestMcv: 0.75, date: 10),
            encoderRecord(id: 2, loadKg: 80.2, bestMcv: 0.85, date: 20),
            encoderRecord(id: 3, loadKg: 81.0, bestMcv: 0.60, date: 30),
        ]
        let grouped = AthleteComparison.encoderRecordClusters(records, toleranceKg: AthleteComparison.encoderSimilarLoadToleranceKg)
        XCTAssertEqual(grouped.count, 2)
        XCTAssertEqual(grouped[0].count, 2)
        let exact = AthleteComparison.encoderRecordClusters(records, toleranceKg: AthleteComparison.encoderLoadToleranceKg)
        XCTAssertEqual(exact.count, 3)

        let mob1 = SavedMobilityEvaluation(
            ownerID: uuid(1),
            createdAt: Date(timeIntervalSince1970: 100),
            readings: [MobilityReading(test: .ankleLunge, left: 10, right: 12)]
        )
        let mob2 = SavedMobilityEvaluation(
            ownerID: uuid(1),
            createdAt: Date(timeIntervalSince1970: 200),
            readings: [MobilityReading(test: .ankleLunge, left: 14, right: 14)]
        )
        let data = AthleteComparisonData(measurements: [], encoderRecords: [], mobilityEvaluations: [mob2, mob1])
        let options = AthleteComparison.seriesOptions([data])
        XCTAssertTrue(options.contains(.mobility(test: .ankleLunge)))
        let stats = AthleteComparison.stats(data: data, series: .mobility(test: .ankleLunge))
        XCTAssertEqual(stats?.count, 2)
        XCTAssertEqual(stats?.best, 14)
        XCTAssertEqual(stats?.average, 12.5)
        let trend = AthleteComparison.trendPoints(data: data, series: .mobility(test: .ankleLunge))
        XCTAssertEqual(trend.map(\.value), [11, 14])

        XCTAssertEqual(AthleteComparison.deltaPercentFromLeader(value: 45, leaderValue: 50) ?? .nan, -10.0, accuracy: 1e-9)
        XCTAssertNil(AthleteComparison.deltaPercentFromLeader(value: 10, leaderValue: 0))
    }
}
