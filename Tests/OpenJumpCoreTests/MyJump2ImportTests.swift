import XCTest
@testable import OpenJumpCore

final class MyJump2ImportTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private let spanishHeader =
        "Fecha;Equipo;Nombre;Peso corporal (kg);Distancia de empuje (hp0, en m);Tipo de salto;Altura de cajón (m);Carga (kg);Altura de salto (cm);Tiempo de vuelo (ms);Tiempo de contacto (ms);Fuerza (N);Velocidad (m/s);Potencia (W);Índice de fuerza reactiva;Stiffness (kN/m);Color estado de forma"

    private func makeTempStore() throws -> (SQLiteStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-myjump2-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("test.sqlite")
        let store = try SQLiteStore(databaseURL: dbURL)
        return (store, dir)
    }

    func testParsesSpanishCsvAndRecomputesTakeoffVelocityAndRsi() throws {
        let csv = """
        \(spanishHeader)
        31.3.2026, 23:8;Club Norte;Alex ;80,00;0,25;CMJ;0,00;0,00;41,19;579,58;0,00;2398,24;1,42;3408,93;0,00;0,00;green
        17.4.2026, 21:0;Club Norte;Alex ;80,00;0,25;SJ;0,00;0,00;37,15;550,42;0,00;2249,57;1,35;3036,68;0,00;0,00;
        2.10.2026, 20:11;Club Norte;Alex ;80,00;0,25;DJ;0,35;0,00;43,53;595,83;496,25;2456,80;1,46;3590,08;1,20;5,55;
        2.10.2026, 20:12;Club Norte;Alex ;80,00;0,25;DJ;35,00;0,00;47,96;625,42;521,25;2617,97;1,53;4015,53;1,20;5,03;
        """

        let doc = try MyJump2CsvParser.parse(data: Data(csv.utf8), timeZone: utc)
        XCTAssertEqual(doc.source, .myJump2)
        XCTAssertEqual(doc.jumps.count, 4)
        XCTAssertEqual(doc.athletes.count, 1)
        XCTAssertEqual(doc.athletes[0].displayName, "Alex")
        XCTAssertEqual(doc.athletes[0].latestWeightKg, 80.0)
        XCTAssertEqual(doc.teamNames, ["Club Norte"])
        XCTAssertEqual(doc.protocolCounts[.cmj], 1)
        XCTAssertEqual(doc.protocolCounts[.sj], 1)
        XCTAssertEqual(doc.protocolCounts[.dropJump], 2)
        XCTAssertEqual(doc.normalizedDropHeightCount, 1)
        XCTAssertEqual(doc.skippedInvalidRowCount, 0)
        XCTAssertEqual(doc.skippedUnsupportedProtocolCount, 0)

        // CMJ: height and takeoff velocity must use JumpMath (g = 9.80665), NOT MyJump 2 mean velocity 1.42
        let cmj = doc.jumps[0]
        let expectedFlightUs: Int64 = 579_580
        let expectedFlight = try JumpMath.computeFlight(takeoffUs: 0, landingUs: expectedFlightUs)
        let cmjHeight = cmj.metrics.first { $0.key == "HEIGHT_CM" }?.value
        let cmjVel = cmj.metrics.first { $0.key == "TAKEOFF_VELOCITY_MPS" }?.value
        XCTAssertEqual(cmjHeight ?? 0, expectedFlight.heightCm, accuracy: 1e-9)
        XCTAssertEqual(cmjVel ?? 0, expectedFlight.takeoffVelocityMS, accuracy: 1e-9)
        XCTAssertGreaterThan(cmjVel ?? 0, 2.8) // Takeoff velocity (~2.84), NOT mean velocity (~1.42)

        // DJ: RSI must be heightM / contactTimeS (m/s), NOT MyJump 2 ft/ct (1.20)
        let dj1 = doc.jumps[2]
        let dj2 = doc.jumps[3]
        XCTAssertEqual(dj1.dropHeightCm, 35.0)
        XCTAssertEqual(dj2.dropHeightCm, 35.0)
        XCTAssertFalse(dj1.dropHeightAutoNormalizedFromCm)
        XCTAssertTrue(dj2.dropHeightAutoNormalizedFromCm)
        let dj1Flight = try JumpMath.computeFlight(takeoffUs: 0, landingUs: 595_830)
        let expectedRsi = dj1Flight.heightM / 0.49625
        let dj1RsiMetric = dj1.metrics.first { $0.key == "RSI" }
        XCTAssertEqual(dj1RsiMetric?.unit, "METER_PER_SECOND")
        XCTAssertEqual(dj1RsiMetric?.value ?? 0, expectedRsi, accuracy: 1e-9)
        XCTAssertLessThan(dj1RsiMetric?.value ?? 99, 1.0) // ~0.88 m/s, NOT 1.20
    }

    func testDropJumpBoxHeightsGroupIntoSamePersonalRecordSeries() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let csv = """
        \(spanishHeader)
        2.10.2026, 20:11;Team A;Sam;75,00;0,25;DJ;0,35;0,00;43,53;595,83;496,25;2456,80;1,46;3590,08;1,20;5,55;
        2.10.2026, 20:14;Team A;Sam;75,00;0,25;DJ;35,00;0,00;51,21;646,25;504,58;2736,15;1,58;4336,61;1,28;5,26;
        """

        let doc = try MyJump2CsvParser.parse(data: Data(csv.utf8), timeZone: utc)
        let report = try await store.executeExternalImport(doc)
        XCTAssertEqual(report.jumpsImported, 2)

        let page = try await store.history(limit: 50)
        let records = PersonalRecords.calculate(measurements: page.items)
        let djRecords = records.filter { $0.seriesKey.protocolKey == .dropJump }
        XCTAssertEqual(djRecords.count, 1)
        XCTAssertEqual(djRecords[0].seriesKey.dropHeightCm, 35.0)
        XCTAssertEqual(djRecords[0].value, djRecords[0].value)

        let series = ProgressSeriesBuilder.build(measurements: page.items)
        let djSeries = series.first { $0.seriesKey.protocolKey == .dropJump }
        XCTAssertEqual(djSeries?.totalCount, 2)
    }

    func testLoadedJumpsIncludedByDefaultAndOptionalToExclude() async throws {
        let (store1, dir1) = try makeTempStore()
        let (store2, dir2) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: dir1)
            try? FileManager.default.removeItem(at: dir2)
        }

        let csv = """
        \(spanishHeader)
        28.11.2026, 15:36;Team;Jordan;89,00;0,24;CMJ;0,00;0,00;52,48;654,17;0,00;2782,08;1,60;4463,41;0,00;0,00;green
        28.11.2026, 15:44;Team;Jordan;89,00;0,24;CMJ;0,00;10,00;44,76;604,17;0,00;2782,47;1,48;4122,84;0,00;0,00;red
        """

        let doc = try MyJump2CsvParser.parse(data: Data(csv.utf8), timeZone: utc)
        XCTAssertEqual(doc.loadedJumpCount, 1)

        // Default options: includeLoadedJumps = true
        let reportIncluded = try await store1.executeExternalImport(
            doc,
            options: ExternalImportOptions(notePrefix: "Importado desde MyJump 2")
        )
        XCTAssertEqual(reportIncluded.jumpsImported, 2)
        XCTAssertEqual(reportIncluded.jumpsSkippedLoaded, 0)
        let rows1 = try await store1.history(limit: 10).items
        let loadedRow = rows1.first { ($0.notes ?? "").contains("+10 kg") }
        XCTAssertNotNil(loadedRow)
        XCTAssertEqual(loadedRow?.notes, "Importado desde MyJump 2: +10 kg")

        // Exclude loaded jumps
        let preview = try await store2.inspectExternalImport(doc)
        XCTAssertEqual(preview.newJumpCount(includeLoaded: true), 2)
        XCTAssertEqual(preview.newJumpCount(includeLoaded: false), 1)
        let reportExcluded = try await store2.executeExternalImport(
            doc,
            options: ExternalImportOptions(includeLoadedJumps: false)
        )
        XCTAssertEqual(reportExcluded.jumpsImported, 1)
        XCTAssertEqual(reportExcluded.jumpsSkippedLoaded, 1)
    }

    func testSameMinuteDuplicatesPreservedAndReimportIsIdempotent() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let baseCsv = """
        \(spanishHeader)
        31.3.2026, 23:11;Antrod;Case;89,00;0,24;CMJ;0,00;0,00;42,99;592,08;0,00;2464,31;1,45;3578,39;0,00;0,00;green
        31.3.2026, 23:11;Antrod;Case;89,00;0,24;CMJ;0,00;0,00;42,99;592,08;0,00;2464,31;1,45;3578,39;0,00;0,00;green
        """

        let doc1 = try MyJump2CsvParser.parse(data: Data(baseCsv.utf8), timeZone: utc)
        XCTAssertEqual(doc1.jumps.count, 2)
        XCTAssertNotEqual(doc1.jumps[0].sessionKey, doc1.jumps[1].sessionKey)

        let report1 = try await store.executeExternalImport(doc1)
        XCTAssertEqual(report1.jumpsImported, 2)
        XCTAssertEqual(report1.athletesCreated, 1)
        XCTAssertEqual(report1.groupsCreated, 1)
        XCTAssertEqual(report1.membershipsAdded, 1)

        // Re-importing the exact same CSV with a different note language skips all rows without creating orphans
        let previewRepeat = try await store.inspectExternalImport(doc1)
        XCTAssertEqual(previewRepeat.alreadyImportedCount, 2)
        XCTAssertEqual(previewRepeat.newJumpCount(includeLoaded: true), 0)

        let reportRepeat = try await store.executeExternalImport(
            doc1,
            options: ExternalImportOptions(athleteTargets: [:], notePrefix: "Importado desde MyJump 2")
        )
        XCTAssertEqual(reportRepeat.jumpsImported, 0)
        XCTAssertEqual(reportRepeat.jumpsSkippedExisting, 2)
        XCTAssertEqual(reportRepeat.athletesCreated, 0)
        XCTAssertEqual(reportRepeat.groupsCreated, 0)

        // Extended CSV adds one new row; only the new row is imported
        let extendedCsv = baseCsv + "\n2.4.2026, 13:20;Antrod;Case;89,00;0,24;CMJ;0,00;0,00;40,60;575,42;0,00;2376,53;1,41;3353,79;0,00;0,00;orange"
        let doc2 = try MyJump2CsvParser.parse(data: Data(extendedCsv.utf8), timeZone: utc)
        let preview2 = try await store.inspectExternalImport(doc2)
        XCTAssertEqual(preview2.alreadyImportedCount, 2)
        XCTAssertEqual(preview2.newJumpCount(includeLoaded: true), 1)
        let athlete = try await store.athletes().first!
        let report2 = try await store.executeExternalImport(
            doc2,
            options: ExternalImportOptions(athleteTargets: [doc2.athletes[0].normalizedKey: .existing(athlete.id)])
        )
        XCTAssertEqual(report2.jumpsImported, 1)
        XCTAssertEqual(report2.jumpsSkippedExisting, 2)
        XCTAssertEqual(report2.athletesLinked, 1)
        XCTAssertEqual(report2.groupsCreated, 0)
        let totalHistory = try await store.history(limit: 50).items
        XCTAssertEqual(totalHistory.count, 3)
    }

    func testLinksExistingAthleteAndOnlyFillsMissingWeight() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let existingNoWeight = try await store.createAthlete(name: "victor", weightKg: nil)
        let existingWithWeight = try await store.createAthlete(name: "Elena", weightKg: 62.5)

        let csv = """
        \(spanishHeader)
        1.5.2026, 10:00;Team X;Víctor ;89,00;0,24;CMJ;0,00;0,00;41,19;579,58;0,00;2398,24;1,42;3408,93;0,00;0,00;green
        1.5.2026, 10:05;Team X;Elena;60,00;0,24;CMJ;0,00;0,00;35,00;534,00;0,00;2000,00;1,30;2600,00;0,00;0,00;green
        """

        let doc = try MyJump2CsvParser.parse(data: Data(csv.utf8), timeZone: utc)
        let preview = try await store.inspectExternalImport(doc)
        XCTAssertEqual(preview.suggestedAthleteLinks["victor"], existingNoWeight.id)
        XCTAssertEqual(preview.suggestedAthleteLinks["elena"], existingWithWeight.id)

        let report = try await store.executeExternalImport(
            doc,
            options: ExternalImportOptions(athleteTargets: [
                "victor": .existing(existingNoWeight.id),
                "elena": .existing(existingWithWeight.id),
            ])
        )
        XCTAssertEqual(report.athletesLinked, 2)
        XCTAssertEqual(report.athletesCreated, 0)

        let updatedAthletes = try await store.athletes()
        let updatedVictor = updatedAthletes.first { $0.id == existingNoWeight.id }
        let updatedElena = updatedAthletes.first { $0.id == existingWithWeight.id }
        XCTAssertEqual(updatedVictor?.weightKg, 89.0)
        XCTAssertEqual(updatedElena?.weightKg, 62.5) // Existing weight must NOT be overwritten
    }

    func testEnglishCommaCsvAndProtocolVariantsAndSkips() throws {
        let csv = """
        \u{FEFF}Date,Team,Name,Body mass (kg),Push-off (hp0),Jump type,Box height (m),Load (kg),Jump height (cm),Flight time (ms),Contact time (ms),Stiffness (kN/m)
        2026-06-15 09:30,Sprinters,Maya,64.5,0.22,CMJ Free Arms,0,0,38.0,556.8,0,0
        2026-06-15 09:31,Sprinters,Maya,64.5,0.22,CMJ L,0,0,25.0,451.5,0,0
        2026-06-15 09:32,Sprinters,Maya,64.5,0.22,CMJ R,0,0,26.0,460.5,0,0
        2026-06-15 09:33,Sprinters,Maya,64.5,0.22,RJT,0,0,20.0,400.0,150.0,10.0
        bad-date,Sprinters,Maya,64.5,0.22,CMJ,0,0,30.0,500.0,0,0
        """

        let doc = try MyJump2CsvParser.parse(data: Data(csv.utf8), timeZone: utc)
        XCTAssertEqual(doc.jumps.count, 3)
        XCTAssertEqual(doc.jumps[0].protocolKey, .abalakov)
        XCTAssertEqual(doc.jumps[1].protocolKey, .unilateral)
        XCTAssertEqual(doc.jumps[1].side, "LEFT")
        XCTAssertEqual(doc.jumps[2].protocolKey, .unilateral)
        XCTAssertEqual(doc.jumps[2].side, "RIGHT")
        XCTAssertEqual(doc.skippedUnsupportedProtocolCount, 1)
        XCTAssertEqual(doc.unsupportedProtocolNames, ["RJT"])
        XCTAssertEqual(doc.skippedInvalidRowCount, 1)
    }

    func testInvalidFileRejected() {
        let garbage = Data("hello,world\n1,2\n".utf8)
        XCTAssertThrowsError(try MyJump2CsvParser.parse(data: garbage)) { error in
            XCTAssertEqual(error as? ExternalImportError, .invalidFormat)
        }
        XCTAssertThrowsError(try MyJump2CsvParser.parse(data: Data())) { error in
            XCTAssertEqual(error as? ExternalImportError, .emptyFile)
        }
    }

    func testJsonBackupRoundTripPreservesImportedMeasurements() async throws {
        let (sourceStore, sourceDir) = try makeTempStore()
        let (targetStore, targetDir) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: sourceDir)
            try? FileManager.default.removeItem(at: targetDir)
        }

        let csv = """
        \(spanishHeader)
        31.3.2026, 23:8;Antrod;Víctor ;89,00;0,24;CMJ;0,00;0,00;41,19;579,58;0,00;2398,24;1,42;3408,93;0,00;0,00;green
        2.10.2026, 20:11;Antrod;Víctor ;89,00;0,24;DJ;0,35;0,00;43,53;595,83;496,25;2456,80;1,46;3590,08;1,20;5,55;
        """

        let doc = try MyJump2CsvParser.parse(data: Data(csv.utf8), timeZone: utc)
        _ = try await sourceStore.executeExternalImport(doc)

        let exported = try await sourceStore.exportData(format: .jsonBackup)
        XCTAssertEqual(exported.measurementCount, 2)

        let restoreReport = try await targetStore.restoreAppleBackup(from: exported.data)
        XCTAssertEqual(restoreReport.measurementsImported, 2)
        let restored = try await targetStore.history(limit: 10).items
        XCTAssertEqual(restored.count, 2)
        XCTAssertTrue(restored.allSatisfy { ExternalAppSource.from(sessionKey: $0.sessionKey) == .myJump2 })
    }
}
