import XCTest
@testable import OpenJumpCore

/// Slice 2E localization parity gate, runnable under `swift test` on
/// Ubuntu. It reads the app's `.strings` resources directly from the
/// repository layout (resolved relative to this file) without coupling
/// `OpenJumpCore` to any bundle resource.
final class LocalizationParityTests: XCTestCase {
    private struct StringsParseError: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    private var resourcesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // OpenJumpCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
            .appendingPathComponent("Sources/OpenJumpApple/Resources")
    }

    private var expectedLocalizations: Set<String> {
        ["es", "es-419", "en", "fr", "de", "pt-BR", "pt-PT", "it", "tr", "pl", "ja", "ko", "hi", "zh-Hans"]
    }

    func testMobilityConfirmationAndAnalysisToolsAreLocalized() throws {
        for name in expectedLocalizations {
            let strings = try parseStrings(at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings"))
            for key in ["mobility.saved", "mobility.newEvaluation", "team.tools", "encoder.demoSquat", "home.demo.cta", "fvp.title"] {
                XCTAssertFalse(strings[key, default: ""].isEmpty, "\(name) missing \(key)")
            }
        }
    }

    func testJumpFeedbackIsLocalized() throws {
        for name in expectedLocalizations {
            let strings = try parseStrings(at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings"))
            for key in ["jumps.height.calculation", "jumps.height.gravity", "jumps.demo.measureOwn", "jumps.result.saving", "jumps.action.advanceToLanding", "jumps.action.pauseForLanding"] {
                XCTAssertFalse(strings[key, default: ""].isEmpty, "\(name) missing \(key)")
            }
        }
    }

    func testAllFourteenLocalesHaveExactKeyAndPlaceholderParityWithEnglish() throws {
        let localizations = try localizationNames()
        XCTAssertEqual(Set(localizations), expectedLocalizations)
        XCTAssertEqual(localizations.count, 14)

        let english = try parseStrings(at: resourcesDirectory.appendingPathComponent("en.lproj/Localizable.strings"))
        XCTAssertFalse(english.isEmpty)

        for name in localizations {
            let strings = try parseStrings(
                at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings")
            )
            XCTAssertEqual(Set(strings.keys), Set(english.keys), "\(name).lproj key set must match en.lproj exactly")
            for (key, englishValue) in english {
                guard let value = strings[key] else { continue }
                XCTAssertEqual(
                    placeholderTokens(in: value),
                    placeholderTokens(in: englishValue),
                    "\(name).lproj placeholder mismatch for \(key)"
                )
            }
        }
    }

    func testEveryLocaleHasParseableInfoPlistStrings() throws {
        for name in try localizationNames() {
            let strings = try parseStrings(
                at: resourcesDirectory.appendingPathComponent("\(name).lproj/InfoPlist.strings")
            )
            XCTAssertEqual(Set(strings.keys), ["NSCameraUsageDescription", "NSPhotoLibraryAddUsageDescription", "NSPhotoLibraryUsageDescription"], "\(name).lproj InfoPlist keys")
        }
    }

    func testAngleStudioAndTemplateKeysResolveInEnglish() throws {
        let en = try parseStrings(at: resourcesDirectory.appendingPathComponent("en.lproj/Localizable.strings"))
        for template in AnglePlacementTemplate.allCases {
            XCTAssertNotNil(en[template.titleKey], "missing title key \(template.titleKey)")
            if let guide = template.guide {
                for key in [guide.landmarkAKey, guide.landmarkBKey, guide.landmarkCKey, guide.setupKey] {
                    XCTAssertNotNil(en[key], "missing guide key \(key) for \(template.key)")
                }
            }
            XCTAssertNotNil(en[template.suggestedPreset.titleKey], "missing preset key \(template.suggestedPreset.titleKey)")
            XCTAssertNotNil(en["angles.formula.\(template.readingFormula.rawValue)"], "missing formula key for \(template.readingFormula.rawValue)")
        }
        for preset in AngleClinicalPreset.allCases {
            XCTAssertNotNil(en[preset.titleKey], "missing preset key \(preset.titleKey)")
        }
        let formulas = [
            "DIRECT", "SUPPLEMENTARY_180", "EXCESS_OVER_90", "EXCESS_OVER_90_FROM_C",
            "DEFICIT_BELOW_90", "KNEE_EXTENSION_SIGNED", "MODIFIED_THOMAS_SIGNED",
        ]
        for formula in formulas {
            XCTAssertNotNil(en["angles.formula.\(formula)"], "missing formula key \(formula)")
        }
        for key in [
            "angles.steps.frame", "angles.steps.guide", "angles.steps.mark", "angles.steps.save",
            "angles.snap", "angles.loupe", "angles.undo", "angles.redo", "angles.precision",
            "angles.compare.reference", "angles.compare.empty", "angles.zoomIn", "angles.zoomOut",
            "angles.zoomReset", "angles.cancelDraft", "angles.adjustDraft", "angle_ref_compare",
            "angle_ref_difference", "angle_ref_horizontal", "angle_ref_vertical", "angle_ref_reuse",
            "angle_multi_frame_frame_label",
            "horizontal.mode.video", "horizontal.mode.manual",
            "horizontal.manual.title", "horizontal.manual.body", "horizontal.manual.label",
            "horizontal.manual.error", "horizontal.manual.detailNote", "horizontal.method.direct",
            "report.title.athlete", "report.title.measurement", "report.title.angle", "report.title.encoder",
            "report.generated", "report.period.all", "report.period.7", "report.period.30",
            "report.section.profile", "report.section.summary", "report.section.results",
            "report.section.mobility", "report.section.angles", "report.section.fvp",
            "report.section.encoder", "report.section.events",
            "report.noData", "report.latestOnly", "report.privacy", "report.export",
            "report.preparing", "report.failed", "report.writeFailed", "report.empty",
            "report.tooLarge", "report.disclaimer", "report.includeNotes", "report.share",
            "report.save", "report.column.test", "report.column.quality", "report.column.reasons",
            "report.column.method", "report.field.formula", "report.field.template",
            "report.column.result", "report.field.analysis", "report.encoderBestOnly",
            "report.noMarks", "report.tooLarge.session", "encoder.mcv",
            "common.experimental", "encoder.experimental.title",
            "encoder.experimental.body", "encoder.experimental.calibrationHint",
            "encoder.plate.fourPoints", "encoder.plate.fourPointsHint", "encoder.plate.fourPointsRetry",
            "encoder.plate.outsideFrame", "encoder.plate.adjusted", "encoder.plate.uncertain",
            "encoder.plate.acceptAsIs", "encoder.plate.handleMajor", "encoder.plate.handleMinor",
            "encoder.plate.handleHint", "encoder.live.mode.plate", "encoder.live.mode.freePoint",
            "encoder.live.free.instructionA", "encoder.live.free.instructionB",
            "encoder.live.free.instructionTarget", "encoder.live.free.instruction",
            "encoder.live.free.modeHint", "encoder.live.free.referenceLength",
            "encoder.live.free.referenceInvalid", "encoder.live.free.presets",
            "encoder.live.free.reset", "encoder.live.free.tooClose", "encoder.live.free.target",
            "encoder.live.free.reticle", "encoder.live.free.lostRelock", "angle_frame_anchor",
            "encoder.plate.rotateLeft", "encoder.plate.rotateRight", "encoder.plate.grow",
            "encoder.plate.shrink", "encoder.plate.fourPointsSeek", "encoder.quality.reasons",
            "encoder.plate.dragHint", "encoder.plate.fineAdjust", "encoder.plate.redetect",
            "encoder.plate.detecting", "encoder.plate.needsCheck",
            "encoder.plate.centerHandle", "encoder.plate.centerHint",
            "encoder.ab.dragHint", "encoder.ab.lowPrecisionWarning",
            "encoder.ab.weakSeedWarning", "encoder.ab.referenceInvalid",
            "encoder.live.config.startCountdown", "encoder.live.config.autoLockFocus",
            "encoder.live.plate.reacquiring", "encoder.live.plate.tooSmallWarning",
            "encoder.live.lowFpsWarning", "encoder.live.saveAndFinish",
            "encoder.live.restTimer", "encoder.live.quickSetup.title",
            "encoder.live.quickSetup.plateDiameter", "encoder.live.voice.autoStop",
            "encoder.reason.unreliableTime", "encoder.reason.incompletePhase", "encoder.reason.trackingLost",
            "encoder.reason.uncertainTracking", "encoder.reason.lowConfidence", "encoder.reason.ptsGap",
            "encoder.reason.turnaroundGap", "encoder.reason.insufficientSamplingRate",
            "encoder.reason.discontinuity", "encoder.reason.romOutlier",
            "preflight.title", "preflight.profile.jump", "preflight.profile.encoder",
            "preflight.metric.resolution", "preflight.metric.frames", "preflight.metric.fps",
            "preflight.metric.duration", "preflight.metric.maxGap", "preflight.metric.irregular",
            "preflight.ok", "preflight.counts", "preflight.disclaimer", "preflight.open",
            "preflight.severity.blocker", "preflight.severity.warning", "preflight.severity.info",
            "preflight.issue.invalidDimensions", "preflight.issue.tooFewFrames",
            "preflight.issue.nonMonotonicTimestamps", "preflight.issue.duplicateTimestamps",
            "preflight.issue.lowResolution", "preflight.issue.lowFrameRate",
            "preflight.issue.shortDuration", "preflight.issue.longDuration",
            "preflight.issue.irregularTimestamps", "preflight.issue.largeGap",
            "frame.step.back10", "frame.step.forward10", "frame.step.reviewNote",
            "angles.a11y.rotor", "angles.a11y.readout", "angles.a11y.snapped",
            "angles.a11y.snappedEdge", "angles.a11y.snapOn", "angles.a11y.snapOff",
            "jumps.camera.timer", "jumps.camera.timerOff", "jumps.camera.timerSeconds",
            "jumps.camera.countdown", "jumps.camera.countdownCancel",
            "jumps.camera.horizon", "jumps.camera.horizonLevel",
            "jumps.camera.horizonLeft", "jumps.camera.horizonRight",
            "encoder.live.velocityChart", "encoder.live.velocityChartValue",
            "encoder.live.getReady", "encoder.live.startCountdown",
            "encoder.live.startCountdownCancel", "encoder.live.velocityPeak",
            "encoder.live.velocityMin", "encoder.live.velocityTarget",
            "encoder.live.startNow", "playback.speed", "videoExport.slowMotionSilent",
            "videoExport.outputDuration", "videoExport.slowMotionTooLong",
            "videoExport.errorDurationTooLong",
            "angles.vision.title", "angles.vision.intro", "angles.vision.side",
            "angles.vision.sideLeft", "angles.vision.sideRight",
            "angles.vision.suggest", "angles.vision.apply",
            "angles.vision.unsupported", "angles.vision.lowConfidence",
            "angles.vision.confidence", "angles.vision.errorNoPose",
            "angles.vision.errorMissing", "angles.vision.errorVisionFailed",
            "angles.vision.errorMultiplePeople", "angles.vision.errorOutOfFrame",
            "angles.vision.sideHint", "angles.vision.draftInProgress",
            "angles.vision.errorApplyFailed", "angles.vision.applied",
            "testing.newSession", "team.summary", "team.tools", "team.tool.athletes",
            "team.tool.athletes.description", "team.tool.groups.description",
            "team.tool.testing.description", "team.tool.comparison.description",
            "team.recent.title", "team.recent.empty", "team.emptyRoster",
            "team.mode", "team.summary.athletes", "team.summary.groups",
            "team.summary.openHint",
            "history.family", "history.family.all", "history.family.jumps",
            "history.family.encoder", "history.family.mobility",
            "history.region", "history.method", "history.method.manual",
            "history.method.video",
            "pr.banner.firstTitle", "pr.banner.newTitle", "pr.banner.firstDetail",
            "pr.banner.improvedDetail", "pr.banner.dismiss",
            "angles.side", "angles.side.unspecified", "backup.templates",
            "angles.templates.title", "angles.templates.manage", "angles.templates.my",
            "angles.templates.new", "angles.templates.edit", "angles.templates.name",
            "angles.templates.base", "angles.templates.landmarkA", "angles.templates.landmarkB",
            "angles.templates.landmarkC", "angles.templates.setupNote", "angles.templates.defaultPreset",
            "angles.templates.placeholderLandmark", "angles.templates.placeholderSetup",
            "angles.templates.archive", "angles.templates.restore", "angles.templates.deleteConfirm",
            "angles.templates.inUse", "angles.templates.active", "angles.templates.archived",
            "angles.templates.empty", "angles.templates.errorName", "angles.templates.errorOther",
            "angles.templates.notice", "angles.template.customMissing",
            "angles.trends.title", "angles.trends.empty", "angles.trends.filterEmpty",
            "angles.trends.summary.sessions", "angles.trends.summary.span",
            "angles.trends.summary.latest", "angles.trends.summary.range",
            "angles.trends.firstSession", "angles.trends.chart.caption",
            "angles.trends.table.title", "angles.trends.table.showing", "angles.trends.table.frame",
            "angles.trends.table.extra", "angles.trends.table.primary", "angles.trends.table.delta",
            "angles.trends.table.caption",
            "angles.trends.compare.title", "angles.trends.compare.button",
            "angles.trends.compare.previous", "angles.trends.compare.current",
            "angles.trends.compare.noPrevious", "angles.trends.compare.unowned",
            "angles.trends.compare.noData", "angles.trends.view", "angles.trends.entry",
            "angles.trends.ownerRequired", "angles.trends.mark", "angles.trends.side.all",
            "angles.trends.meta", "angles.trends.cap", "angles.trends.error",
            "export.includeVideos", "export.includeVideosHint", "export.archivedVideos",
            "export.mediaBackupScopeVideos", "backup.restoreVideos", "backup.restoreVideosHint",
            "backup.videosSkipped", "backup.tooLarge", "backup.mediaUnavailable",
            "backup.preparing", "backup.mediaBackupScope",
            "mobility.linked.title", "mobility.linked.badge",
            "mobility.linked.readOnlyNote", "mobility.linked.open", "mobility.linked.token",
            "mobility.angle.measure", "mobility.angle.measureHint",
            "mobility.guide.animated", "mobility.guide.static", "mobility.linked.revision", "mobility.linked.analysisRef",
            "mobility.angle.ownerUnavailable",
            "settings.storage.clearVideos", "settings.storage.clearVideosConfirm",
            "settings.storage.clearVideosHint", "settings.storage.noVideos",
            "angles.mobility.contextTitle", "angles.mobility.contextBody",
        ] {
            XCTAssertNotNil(en[key], "missing Angle Studio key \(key)")
        }
    }

    func testPortedFormatStringsUseObjectPlaceholders() throws {
        // Android `%s` placeholders do not accept Swift String arguments in
        // String(format:); ported keys must use `%@` for strings.
        for name in try localizationNames() {
            let strings = try parseStrings(
                at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings")
            )
            for (key, value) in strings {
                XCTAssertFalse(
                    value.contains("$s") || value.contains("%s"),
                    "\(name): \(key) still uses a C-string placeholder: \(value)"
                )
            }
        }
    }

    func testVisionConfidenceFormatStringHasNoStrayPercent() throws {
        // `String(format:)` call sites with localized formats must have exactly
        // the expected %@ token and no bare/unsupported percent sequence (e.g.
        // a translated "100%" would otherwise corrupt the argument).
        for name in try localizationNames() {
            let strings = try parseStrings(
                at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings")
            )
            // Two string args: person's side and formatted confidence.
            let value = try XCTUnwrap(strings["angles.vision.confidence"], "\(name)")
            XCTAssertEqual(placeholderTokens(in: value), ["%@", "%@"], "\(name): \(value)")
            var stripped = value
            for token in ["%1$@", "%2$@", "%@"] {
                stripped = stripped.replacingOccurrences(of: token, with: "")
            }
            XCTAssertFalse(stripped.contains("%"), "\(name) stray percent: \(value)")
        }
    }

    func testPRBannerFormatStringsHaveNoStrayPercent() throws {
        // Every `String(format:)` PR banner format must contain exactly its
        // expected %@ tokens and no stray percent (e.g. "100%" in a translation).
        let expected: [String: [String]] = [
            "pr.banner.firstDetail": ["%@", "%@"],
            "pr.banner.improvedDetail": ["%@", "%@", "%@"],
        ]
        for name in try localizationNames() {
            let strings = try parseStrings(
                at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings")
            )
            for (key, tokens) in expected {
                let value = try XCTUnwrap(strings[key], "\(name): missing \(key)")
                XCTAssertEqual(placeholderTokens(in: value), tokens, "\(name): \(value)")
                var stripped = value
                for token in ["%1$@", "%2$@", "%3$@", "%@"] {
                    stripped = stripped.replacingOccurrences(of: token, with: "")
                }
                XCTAssertFalse(stripped.contains("%"), "\(name) \(key) stray percent: \(value)")
            }
        }
    }

    func testAppLanguageMatchesLocaleFoldersOneToOne() throws {
        let folders = Set(try localizationNames())
        let languages = AppLanguage.allCases
        XCTAssertEqual(languages.count, 15, "system + 14 localizations")
        XCTAssertEqual(Set(languages.compactMap { $0.localeIdentifier }), folders)
        XCTAssertEqual(AppLanguage.system.localeIdentifier, nil)
        XCTAssertEqual(AppLanguage.es419.rawValue, "es-419")
        XCTAssertEqual(AppLanguage.es419.localeIdentifier, "es-419")
        XCTAssertEqual(AppLanguage.ptBR.rawValue, "pt-BR")
        XCTAssertEqual(AppLanguage.ptPT.rawValue, "pt-PT")
        XCTAssertEqual(AppLanguage.zhHans.rawValue, "zh-Hans")
        XCTAssertEqual(AppLanguage.zhHans.localeIdentifier, "zh-Hans")
    }

    // MARK: - Helpers

    private func localizationNames() throws -> [String] {
        let entries = try FileManager.default.contentsOfDirectory(
            at: resourcesDirectory, includingPropertiesForKeys: nil
        )
        return entries
            .filter { $0.pathExtension == "lproj" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    /// Strict `"key" = "value";` parser: rejects malformed lines, unescaped
    /// quotes, duplicate keys and empty values, so a broken `.strings` file
    /// fails here instead of silently falling back at runtime.
    private func parseStrings(at url: URL) throws -> [String: String] {
        let text = try String(contentsOf: url, encoding: .utf8)
        var result: [String: String] = [:]
        var inBlockComment = false
        for (lineIndex, rawLine) in text.components(separatedBy: "\n").enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if inBlockComment {
                if line.contains("*/") { inBlockComment = false }
                continue
            }
            if line.isEmpty || line.hasPrefix("//") { continue }
            if line.hasPrefix("/*") {
                if !line.contains("*/") { inBlockComment = true }
                continue
            }
            let pair = try parseStringPair(line, file: url.lastPathComponent, line: lineIndex + 1)
            guard result[pair.key] == nil else {
                throw StringsParseError(message: "\(url.path):\(lineIndex + 1) duplicate key \(pair.key)")
            }
            guard !pair.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw StringsParseError(message: "\(url.path):\(lineIndex + 1) empty value for \(pair.key)")
            }
            result[pair.key] = pair.value
        }
        return result
    }

    private func parseStringPair(_ line: String, file: String, line lineNumber: Int) throws -> (key: String, value: String) {
        var index = line.startIndex
        func failure(_ what: String) -> StringsParseError {
            StringsParseError(message: "\(file):\(lineNumber) expected \(what) in: \(line)")
        }
        func skipSpaces() {
            while index < line.endIndex && (line[index] == " " || line[index] == "\t") {
                index = line.index(after: index)
            }
        }
        func parseQuoted() throws -> String {
            guard index < line.endIndex && line[index] == "\"" else { throw failure("quoted string") }
            index = line.index(after: index)
            var value = ""
            while index < line.endIndex {
                let character = line[index]
                index = line.index(after: index)
                if character == "\\" {
                    guard index < line.endIndex else { throw failure("escape sequence") }
                    let escaped = line[index]
                    index = line.index(after: index)
                    switch escaped {
                    case "n": value.append("\n")
                    case "t": value.append("\t")
                    case "r": value.append("\r")
                    default: value.append(escaped)
                    }
                } else if character == "\"" {
                    return value
                } else {
                    value.append(character)
                }
            }
            throw failure("closing quote")
        }

        skipSpaces()
        let key = try parseQuoted()
        skipSpaces()
        guard index < line.endIndex && line[index] == "=" else { throw failure("'='") }
        index = line.index(after: index)
        skipSpaces()
        let value = try parseQuoted()
        skipSpaces()
        guard index < line.endIndex && line[index] == ";" else { throw failure("';'") }
        index = line.index(after: index)
        skipSpaces()
        guard index == line.endIndex else { throw failure("end of line") }
        return (key, value)
    }

    /// printf-style placeholders, canonicalized: positional prefixes
    /// (`%1$@`) are dropped (argument order is fixed by the call sites) and
    /// `%s` is treated as the object placeholder `%@`. Width, precision and
    /// conversion kind must still match exactly; `%%` is a literal percent.
    private func placeholderTokens(in value: String) -> [String] {
        var tokens: [String] = []
        var index = value.startIndex
        while index < value.endIndex {
            guard value[index] == "%" else {
                index = value.index(after: index)
                continue
            }
            var cursor = value.index(after: index)
            if cursor < value.endIndex && value[cursor] == "%" {
                index = value.index(after: cursor)
                continue
            }
            // Optional positional specifier: digits followed by '$'.
            var scan = cursor
            var digits = ""
            while scan < value.endIndex && value[scan].isNumber {
                digits.append(value[scan])
                scan = value.index(after: scan)
            }
            if !digits.isEmpty && scan < value.endIndex && value[scan] == "$" {
                cursor = value.index(after: scan)
            }
            // Flags/width/precision up to the conversion character.
            var body = ""
            while cursor < value.endIndex && "-+ #0123456789.".contains(value[cursor]) {
                body.append(value[cursor])
                cursor = value.index(after: cursor)
            }
            guard cursor < value.endIndex else {
                index = value.index(after: index)
                continue
            }
            if value[cursor] == "l" {
                // Length modifier (lld): consume one or two 'l's.
                cursor = value.index(after: cursor)
                if cursor < value.endIndex && value[cursor] == "l" {
                    cursor = value.index(after: cursor)
                }
                tokens.append("%" + body + "lld")
            } else if "@dfs".contains(value[cursor]) {
                let conversion = value[cursor] == "s" ? "@" : String(value[cursor])
                tokens.append("%" + body + conversion)
                cursor = value.index(after: cursor)
            } else {
                index = value.index(after: index)
                continue
            }
            index = cursor
        }
        return tokens
    }

    func testReportSourceLiteralKeysResolveInEnglish() throws {
        let en = try parseStrings(at: resourcesDirectory.appendingPathComponent("en.lproj/Localizable.strings"))
        let reportsDirectory = resourcesDirectory
            .deletingLastPathComponent() // OpenJumpApple
            .appendingPathComponent("Reports")
        let files = try FileManager.default.contentsOfDirectory(
            at: reportsDirectory, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        let regex = try NSRegularExpression(pattern: #"AppText\.string\("([^"\\]+)""#)
        var scanned = 0
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            let ns = source as NSString
            for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: match.range(at: 1))
                scanned += 1
                XCTAssertNotNil(en[key], "\(file.lastPathComponent) uses missing key \(key)")
            }
        }
        XCTAssertGreaterThan(scanned, 25)
    }

    func testReportDynamicEnumFamiliesResolveInEnglish() throws {
        let en = try parseStrings(at: resourcesDirectory.appendingPathComponent("en.lproj/Localizable.strings"))
        for exercise in EncoderExercise.allCases {
            XCTAssertNotNil(
                en["encoder.exercise.\(exercise.rawValue.lowercased())"],
                "missing encoder exercise key for \(exercise.rawValue)"
            )
        }
        for test in MobilityTest.allCases {
            XCTAssertNotNil(en["mobility.test.\(test.rawValue)"], "missing mobility test key \(test.rawValue)")
        }
        for formula in ["DIRECT", "SUPPLEMENTARY_180", "EXCESS_OVER_90", "EXCESS_OVER_90_FROM_C",
                        "DEFICIT_BELOW_90", "KNEE_EXTENSION_SIGNED", "MODIFIED_THOMAS_SIGNED"] {
            XCTAssertNotNil(en["angles.formula.\(formula)"], "missing formula key \(formula)")
        }
        for preset in AngleClinicalPreset.allCases {
            XCTAssertNotNil(en["angles.preset.\(preset.rawValue)"], "missing preset key \(preset.rawValue)")
        }
        for quality in FvpQualityState.allCases {
            XCTAssertNotNil(
                en["fvp.quality.\(quality.rawValue.lowercased())"],
                "missing FVP quality key \(quality.rawValue)"
            )
        }
        for proto in SavedProtocol.allCases {
            XCTAssertNotNil(en["protocol.\(proto.rawValue)"], "missing protocol key \(proto.rawValue)")
        }
        for proto in FvpProtocol.allCases {
            XCTAssertNotNil(en["protocol.\(proto.rawValue)"], "missing FVP protocol key \(proto.rawValue)")
        }
    }

    func testAllAppSourceLiteralKeysResolveInEnglish() throws {
        let en = try parseStrings(at: resourcesDirectory.appendingPathComponent("en.lproj/Localizable.strings"))
        let appDirectory = resourcesDirectory.deletingLastPathComponent()
        let regex = try NSRegularExpression(pattern: #"AppText\.string\("([^"\\]+)""#)
        let allowedDynamicPrefixes = ["protocol."]
        var scanned = 0
        let enumerator = FileManager.default.enumerator(
            at: appDirectory, includingPropertiesForKeys: nil
        )
        while let file = enumerator?.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            let ns = source as NSString
            for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: match.range(at: 1))
                if allowedDynamicPrefixes.contains(where: { key.hasPrefix($0) }) { continue }
                scanned += 1
                XCTAssertNotNil(en[key], "\(file.lastPathComponent) uses missing key \(key)")
            }
        }
        XCTAssertGreaterThan(scanned, 500)
    }

    func testOnboardingWelcomeKeysAreLocalized() throws {
        let requiredKeys = [
            "onboarding.step1.chip.jumps.fps",
            "onboarding.step1.chip.jumps.fvp",
            "onboarding.step1.chip.jumps.share",
            "onboarding.step1.chip.strength.live",
            "onboarding.step1.chip.strength.curve",
            "onboarding.step1.chip.strength.export",
            "onboarding.step1.chip.video.angles",
            "onboarding.step1.chip.video.dual",
            "onboarding.step1.chip.video.export",
            "onboarding.step1.chip.mobility.protocols",
            "onboarding.step1.chip.mobility.symmetry",
            "onboarding.step1.chip.mobility.trends",
            "onboarding.capabilities.title",
            "onboarding.capabilities.subtitle",
            "onboarding.capabilities.share.title",
            "onboarding.capabilities.share.body",
            "onboarding.capabilities.compare.title",
            "onboarding.capabilities.compare.body",
            "onboarding.capabilities.reports.title",
            "onboarding.capabilities.reports.body",
            "onboarding.capabilities.local.title",
            "onboarding.capabilities.local.body",
            "onboarding.trySampleJump",
        ]
        for name in expectedLocalizations {
            let strings = try parseStrings(at: resourcesDirectory.appendingPathComponent("\(name).lproj/Localizable.strings"))
            for key in requiredKeys {
                XCTAssertFalse(strings[key, default: ""].isEmpty, "\(name) missing \(key)")
            }
        }
    }
}
