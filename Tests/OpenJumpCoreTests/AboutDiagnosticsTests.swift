import XCTest
@testable import OpenJumpCore

final class AboutDiagnosticsTests: XCTestCase {
    func testAllowedExternalURLsRejectUnapprovedDestinations() {
        XCTAssertEqual(AboutDiagnostics.sourceURL, "https://github.com/cortig00/OpenJump-iOS")
        XCTAssertEqual(AboutDiagnostics.issuesURL, "https://github.com/cortig00/OpenJump-iOS/issues")
        XCTAssertTrue(AboutDiagnostics.isAllowedExternalURL(AboutDiagnostics.sourceURL))
        XCTAssertTrue(AboutDiagnostics.isAllowedExternalURL(AboutDiagnostics.issuesURL))
        XCTAssertTrue(AboutDiagnostics.isAllowedExternalURL(AboutDiagnostics.publicPrivacyURL))
        XCTAssertTrue(AboutDiagnostics.isAllowedExternalURL(AboutDiagnostics.appStoreReviewURL))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("https://apps.apple.com/app/id0000000000"))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("https://buymeacoffee.com/cortig00"))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("http://github.com/cortig00/OpenJump"))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("https://github.com:443/cortig00/OpenJump"))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("http://github.com/cortig00/OpenJump-iOS"))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("https://github.com:443/cortig00/OpenJump-iOS"))
        XCTAssertFalse(AboutDiagnostics.isAllowedExternalURL("https://evil.example/OpenJump"))
    }

    func testFormatDiagnosticsAndMailtoURL() {
        let snapshot = AppDiagnosticSnapshot(
            appVersion: "1.2",
            appBuild: "10",
            systemName: "iOS",
            systemVersion: "17.4",
            deviceModel: "iPhone"
        )
        let text = AboutDiagnostics.formatDiagnostics(
            snapshot,
            labels: DiagnosticLabels(app: "OpenJump", os: "Sistema", device: "Dispositivo")
        )
        XCTAssertEqual(text, "OpenJump 1.2 (10)\nSistema: iOS 17.4\nDispositivo: iPhone")

        let body = AboutDiagnostics.formatProblemReportBody(
            problemLabel: "Problema",
            stepsLabel: "Pasos",
            expectedLabel: "Esperado",
            actualLabel: "Real",
            diagnosticsLabel: "Detalles",
            diagnostics: text
        )
        let url = AboutDiagnostics.problemReportMailtoURL(subject: "OpenJump report", body: body)
        XCTAssertEqual(url?.scheme, "mailto")
        XCTAssertEqual(url?.path, AboutDiagnostics.supportEmail)
        let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first(where: { $0.name == "subject" })?.value, "OpenJump report")
        XCTAssertTrue(items?.first(where: { $0.name == "body" })?.value?.contains("OpenJump 1.2 (10)") == true)
    }

    func testReflowPlainTextLicenseJoinsHardWrapsAndPreservesParagraphs() {
        let raw = """
        GNU GENERAL PUBLIC LICENSE

        This program is free software:
        you can redistribute it and/or modify
        it under the terms of the license.

          Indented notice line
        """
        let reflowed = AboutDiagnostics.reflowPlainTextLicense(raw)
        XCTAssertTrue(reflowed.contains("GNU GENERAL PUBLIC LICENSE\n\n"))
        XCTAssertTrue(reflowed.contains("This program is free software: you can redistribute it and/or modify it under the terms of the license."))
        XCTAssertTrue(reflowed.hasSuffix("\n\nIndented notice line"))
    }

    func testEncoderDisplacementUnitConversionsAndFormatting() {
        let locale = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(MeasurementPresentation.encoderDisplacement(0.55, as: .meters), 0.55, accuracy: 1e-9)
        XCTAssertEqual(MeasurementPresentation.encoderDisplacement(0.55, as: .centimeters), 55, accuracy: 1e-9)
        XCTAssertEqual(MeasurementPresentation.encoderDisplacement(0.55, as: .millimeters), 550, accuracy: 1e-9)
        XCTAssertEqual(MeasurementPresentation.encoderDisplacement(0.254, as: .inches), 10, accuracy: 1e-6)

        XCTAssertEqual(formattedEncoderDisplacement(0.55, unit: .meters, locale: locale).combined, "0.55 m")
        XCTAssertEqual(formattedEncoderDisplacement(0.55, unit: .centimeters, locale: locale).combined, "55 cm")
        XCTAssertEqual(formattedEncoderDisplacement(0.55, unit: .millimeters, locale: locale).combined, "550 mm")
        XCTAssertEqual(formattedEncoderDisplacement(0.254, unit: .inches, locale: locale).combined, "10 in")

        XCTAssertEqual(UnitProfile.metric.encoderDisplacement, .centimeters)
        XCTAssertEqual(UnitProfile.unitedStates.encoderDisplacement, .inches)
        var custom = UnitProfile.metric
        custom.encoderDisplacement = .meters
        XCTAssertEqual(custom.preset, .custom)
    }

    func testInspectBackupReadsCountsForAppleJSONAndAndroidJSON() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-inspect-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let appleURL = root.appendingPathComponent("apple.json")
        let applePayload: [String: Any] = [
            "contract": "openjump-apple-backup",
            "formatVersion": 2,
            "athletes": [["id": "1"], ["id": "2"]],
            "measurements": [["id": "m1"], ["id": "m2"], ["id": "m3"]],
            "encoderSessions": [["id": "e1"]],
            "mobilityEvaluations": [["id": "mob1"]],
            "angleAnalyses": [["id": "a1"], ["id": "a2"]],
            "fvpAssessments": [["id": "f1"]],
        ]
        try JSONSerialization.data(withJSONObject: applePayload).write(to: appleURL)
        let applePreview = try XCTUnwrap(SQLiteStore.inspectBackup(at: appleURL))
        XCTAssertEqual(applePreview.sourceKind, .appleV2)
        XCTAssertEqual(applePreview.athleteCount, 2)
        XCTAssertEqual(applePreview.measurementCount, 3)
        XCTAssertEqual(applePreview.encoderSessionCount, 1)
        XCTAssertEqual(applePreview.mobilityCount, 1)
        XCTAssertEqual(applePreview.angleAnalysisCount, 2)
        XCTAssertEqual(applePreview.fvpAssessmentCount, 1)
        XCTAssertFalse(applePreview.hasVideoSection)

        let androidURL = root.appendingPathComponent("android.json")
        let androidPayload: [String: Any] = [
            "contract": AndroidBackupImporter.contract,
            "formatVersion": AndroidBackupImporter.supportedFormatVersion,
            "tables": [
                "athletes": [["id": "1"]],
                "assessments": [["id": "m1"], ["id": "m2"]],
                "encoderSessions": [["id": "e1"], ["id": "e2"], ["id": "e3"]],
            ],
        ]
        try JSONSerialization.data(withJSONObject: androidPayload).write(to: androidURL)
        let androidPreview = try XCTUnwrap(SQLiteStore.inspectBackup(at: androidURL))
        XCTAssertEqual(androidPreview.sourceKind, .androidV1)
        XCTAssertEqual(androidPreview.athleteCount, 1)
        XCTAssertEqual(androidPreview.measurementCount, 2)
        XCTAssertEqual(androidPreview.encoderSessionCount, 3)
    }

    func testInspectBackupReadsAppleMediaZipCounts() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-inspect-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try SQLiteStore(databaseURL: root.appendingPathComponent("db.sqlite"))
        let images = try PrivateAngleImageStore(directory: root.appendingPathComponent("images", isDirectory: true))
        let dirs = ArchivedVideoDirectories(
            jump: root.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: root.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let athlete = try await store.createAthlete(name: "Test")
        let saved = try await store.save(SavedMeasurement(
            sessionKey: "j1", ownerID: athlete.id, protocolKey: .cmj,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 40, ordinal: 0)]
        ))
        let src = root.appendingPathComponent("clip.mov")
        try Data(repeating: 0xAB, count: 1024).write(to: src)
        _ = try ArchivedVideoStore.archive(sourceURL: src, kind: .jump, entityID: saved.id, baseDirectory: dirs.jump)

        let zipURL = root.appendingPathComponent("backup.zip")
        _ = try await store.exportMediaBackup(
            to: zipURL,
            imageStore: images,
            includeArchivedVideos: true,
            archivedVideos: dirs
        )
        let preview = try XCTUnwrap(SQLiteStore.inspectBackup(at: zipURL))
        XCTAssertEqual(preview.sourceKind, .appleMediaV1)
        XCTAssertEqual(preview.athleteCount, 1)
        XCTAssertEqual(preview.measurementCount, 1)
        XCTAssertEqual(preview.archivedVideoCount, 1)
        XCTAssertTrue(preview.hasVideoSection)
    }
}
