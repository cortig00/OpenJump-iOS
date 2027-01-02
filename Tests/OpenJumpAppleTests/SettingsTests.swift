#if os(iOS)
import XCTest
@testable import OpenJumpApple
@testable import OpenJumpCore

final class SettingsTests: XCTestCase {
    @MainActor
    func testHomeDemoRetiresAfterEitherKindOfSavedActivity() throws {
        let suite = "home-demo-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for (jumps, encoder) in [(true, false), (false, true), (true, true)] {
            let namespace = UUID().uuidString
            let prefs = AppPreferences(defaults: defaults, namespace: namespace)
            XCTAssertFalse(prefs.shouldShowHomeDemo(hasJumps: nil, hasEncoderSessions: false))
            XCTAssertFalse(prefs.shouldShowHomeDemo(hasJumps: false, hasEncoderSessions: nil))
            XCTAssertTrue(prefs.shouldShowHomeDemo(hasJumps: false, hasEncoderSessions: false))
            XCTAssertFalse(prefs.shouldShowHomeDemo(hasJumps: jumps, hasEncoderSessions: encoder))

            let reopened = AppPreferences(defaults: defaults, namespace: namespace)
            XCTAssertFalse(reopened.shouldShowHomeDemo(hasJumps: false, hasEncoderSessions: false))
        }
    }

    @MainActor
    func testMeasurementDefaultsPersistAndApplyToNewWorkflows() throws {
        let suite = "settings-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.jumpCameraFps, RecordingFpsPolicy.defaultPreferredFpsForJumps)
        XCTAssertEqual(preferences.encoderCameraFps, RecordingFpsPolicy.defaultPreferredFpsForEncoder)
        XCTAssertEqual(preferences.plateDiameterCm, 45)
        XCTAssertEqual(preferences.guideModel, .mixed)
        preferences.guideModel = .female
        let app = AppState(preferences: preferences)
        let current = JumpWorkflowState(isViewerActive: false)
        current.synchronize(with: app)
        preferences.markMovementStart = true
        preferences.jumpCameraFps = 120
        preferences.encoderCameraFps = 60
        preferences.plateDiameterCm = 37.5
        preferences.units.horizontalDistance = .feet
        current.synchronize(with: app)
        XCTAssertEqual(current.requiredEvents, [.takeoff, .landing])
        let restored = AppPreferences(defaults: defaults)
        XCTAssertEqual(restored.guideModel, .female)
        XCTAssertEqual(restored.jumpCameraFps, 120)
        XCTAssertEqual(restored.encoderCameraFps, 60)
        XCTAssertEqual(restored.plateDiameterCm, 37.5)
        XCTAssertEqual(restored.units.horizontalDistance, .feet)
        XCTAssertEqual(restored.units.preset, .custom)

        let next = JumpWorkflowState(isViewerActive: false)
        next.synchronize(with: AppState(preferences: restored))
        XCTAssertEqual(next.requiredEvents, [.movementStart, .takeoff, .landing])
        XCTAssertTrue(next.optionalEvents.isEmpty)
        next.requestProtocol(.sj, app: app)
        XCTAssertEqual(next.requiredEvents, [.takeoff, .landing])
        next.requestProtocol(.dropJump, app: app)
        XCTAssertEqual(next.requiredEvents, [.initialContact, .takeoff, .landing])
    }

    @MainActor
    func testInvalidStoredValuesFallBackToOriginalDefaults() throws {
        let suite = "settings-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(999, forKey: "openjump.apple.preferences.jumpCameraFps")
        defaults.set(45, forKey: "openjump.apple.preferences.encoderCameraFps")
        defaults.set(-2, forKey: "openjump.apple.preferences.plateDiameterCm")
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.jumpCameraFps, 0)
        XCTAssertEqual(preferences.encoderCameraFps, 0)
        XCTAssertEqual(preferences.plateDiameterCm, 45)
        XCTAssertFalse(preferences.markMovementStart)
    }

    @MainActor
    func testLegacySingleRecordingFpsSeedsBothModesOnce() throws {
        let suite = "settings-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(120, forKey: "openjump.apple.preferences.jumpCameraFps")
        let migrated = AppPreferences(defaults: defaults)
        XCTAssertEqual(migrated.jumpCameraFps, 120)
        XCTAssertEqual(migrated.encoderCameraFps, 120)
        // Once split, changing Jumps no longer leaks into Encoder on relaunch.
        migrated.jumpCameraFps = 240
        let later = AppPreferences(defaults: defaults)
        XCTAssertEqual(later.jumpCameraFps, 240)
        XCTAssertEqual(later.encoderCameraFps, 120)
        // Explicit Auto is preserved and not replaced by the installation suggestion.
        later.encoderCameraFps = 0
        let auto = AppPreferences(defaults: defaults)
        XCTAssertEqual(auto.encoderCameraFps, 0)
    }

    @MainActor
    func testPreferencesUseIsolatedSuiteAndResolveSelectionConservatively() throws {
        let suite = "openjump-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults, namespace: suite)
        let one = try Athlete(name: "One")
        XCTAssertEqual(prefs.resolveActiveAthlete(in: [one]), one.id)
        let selected = try Athlete(name: "Selected")
        prefs.selectedAthleteID = selected.id
        XCTAssertNil(prefs.resolveActiveAthlete(in: [one]))
        XCTAssertNil(prefs.selectedAthleteID)
        prefs.units = .unitedStates
        XCTAssertEqual(AppPreferences(defaults: defaults, namespace: suite).units, .unitedStates)
    }

    @MainActor
    func testEncoderDefaultLoadsPersistAndClamp() throws {
        let suite = "settings-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(-10.0, forKey: "openjump.apple.preferences.encoderDefaultLoad.SQUAT")
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.defaultLoadKg(for: .squat), 0)
        preferences.setDefaultLoadKg(85, for: .squat)
        preferences.setDefaultLoadKg(999, for: .deadlift)
        let restored = AppPreferences(defaults: defaults)
        XCTAssertEqual(restored.defaultLoadKg(for: .squat), 85)
        XCTAssertEqual(restored.defaultLoadKg(for: .deadlift), 500)
        restored.resetEncoderDefaultLoads()
        XCTAssertEqual(restored.defaultLoadKg(for: .squat), 0)
        XCTAssertEqual(restored.defaultLoadKg(for: .deadlift), 0)
    }

    @MainActor
    func testEncoderDisplacementMigrationPreservesPresets() throws {
        let suite = "settings-disp-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("in", forKey: "openjump.apple.preferences.shortLength")
        defaults.set("ft", forKey: "openjump.apple.preferences.horizontalDistance")
        defaults.set("lb", forKey: "openjump.apple.preferences.mass")
        defaults.set("ftps", forKey: "openjump.apple.preferences.speed")
        let us = AppPreferences(defaults: defaults)
        XCTAssertEqual(us.units.encoderDisplacement, .inches)
        XCTAssertEqual(us.units.preset, .unitedStates)

        us.units.encoderDisplacement = .meters
        let reopened = AppPreferences(defaults: defaults)
        XCTAssertEqual(reopened.units.encoderDisplacement, .meters)
        XCTAssertEqual(reopened.units.preset, .custom)
    }

    @MainActor
    func testImplicitWorkflowAndAnglePreferencesPersistAndValidate() throws {
        let suite = "settings-implicit-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(prefs.anglesEdgeSnapEnabled)
        XCTAssertEqual(prefs.lastJumpProtocol, .cmj)
        XCTAssertNil(prefs.lastDropHeightCm)
        XCTAssertEqual(prefs.lastEncoderExercise, .squat)

        prefs.anglesEdgeSnapEnabled = false
        prefs.lastJumpProtocol = .dropJump
        prefs.lastDropHeightCm = 40
        prefs.lastEncoderExercise = .benchPress

        let restored = AppPreferences(defaults: defaults)
        XCTAssertFalse(restored.anglesEdgeSnapEnabled)
        XCTAssertEqual(restored.lastJumpProtocol, .dropJump)
        XCTAssertEqual(restored.lastDropHeightCm, 40)
        XCTAssertEqual(restored.lastEncoderExercise, .benchPress)

        defaults.set(999.0, forKey: "openjump.apple.preferences.lastDropHeightCm")
        defaults.set("INVALID", forKey: "openjump.apple.preferences.lastJumpProtocol")
        let invalid = AppPreferences(defaults: defaults)
        XCTAssertNil(invalid.lastDropHeightCm)
        XCTAssertEqual(invalid.lastJumpProtocol, .cmj)
    }

    @MainActor
    func testLastBackupCreatedAtPersistsAndClears() throws {
        let suite = "settings-backup-date-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertNil(prefs.lastBackupCreatedAt)
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        prefs.lastBackupCreatedAt = now
        let restored = AppPreferences(defaults: defaults)
        XCTAssertEqual(restored.lastBackupCreatedAt?.timeIntervalSince1970 ?? 0, now.timeIntervalSince1970, accuracy: 0.001)
        restored.lastBackupCreatedAt = nil
        XCTAssertNil(AppPreferences(defaults: defaults).lastBackupCreatedAt)
    }
}
#endif
