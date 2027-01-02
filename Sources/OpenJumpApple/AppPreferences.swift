#if os(iOS)
import Foundation
import Combine
import OpenJumpCore

public enum ExperienceMode: String, CaseIterable, Codable, Sendable {
    case personal
    case coach
}

@MainActor public final class AppPreferences: ObservableObject {
    @Published public var theme: ThemeMode { didSet { defaults.set(theme.rawValue, forKey: key("theme")) } }
    @Published var guideModel: GuideAthleteModel { didSet { defaults.set(guideModel.rawValue, forKey: key("guideModel")) } }
    @Published public var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: key("language")) } }
    @Published public var selectedAthleteID: UUID? { didSet { defaults.set(selectedAthleteID?.uuidString, forKey: key("athlete")) } }
    @Published public var units: UnitProfile {
        didSet {
            if units.preset == .custom {
                lastCustomUnits = units
            }
            persistUnits()
        }
    }
    /// Last custom unit tuple so switching Metric -> US -> Custom restores it.
    private(set) var lastCustomUnits: UnitProfile? {
        didSet { persistLastCustomUnits() }
    }
    /// Okabe-Ito colorblind palette flag (Slice 3C), persisted per namespace.
    @Published public var colorblindMode: Bool { didSet { defaults.set(colorblindMode, forKey: key("colorblindMode")) } }
    /// PDF report branding and print/modern visual style preferences.
    @Published public var reportOrganizationName: String { didSet { defaults.set(reportOrganizationName, forKey: key("reportOrganizationName")) } }
    @Published public var reportCoachName: String { didSet { defaults.set(reportCoachName, forKey: key("reportCoachName")) } }
    @Published public var reportVisualStyle: ReportVisualStyle { didSet { defaults.set(reportVisualStyle.rawValue, forKey: key("reportVisualStyle")) } }
    @Published public var reportLogoRevision: Int = 0
    var reportBranding: ReportBranding {
        ReportBranding(
            organizationName: reportOrganizationName.trimmingCharacters(in: .whitespacesAndNewlines),
            coachName: reportCoachName.trimmingCharacters(in: .whitespacesAndNewlines),
            logoPNGData: ReportBrandLogoStore.loadData()
        )
    }
    /// Whether the first-run onboarding flow has been seen/dismissed.
    @Published public var lastBackupCreatedAt: Date? {
        didSet {
            if let date = lastBackupCreatedAt, date.timeIntervalSince1970 > 0 {
                defaults.set(date.timeIntervalSince1970, forKey: key("lastBackupCreatedAt"))
            } else {
                defaults.removeObject(forKey: key("lastBackupCreatedAt"))
            }
        }
    }
    @Published public var hasSeenOnboarding: Bool { didSet { defaults.set(hasSeenOnboarding, forKey: key("hasSeenOnboarding")) } }
    /// Personal (single athlete) vs Coach (team/multiple athletes) experience mode.
    @Published public var experienceMode: ExperienceMode { didSet { defaults.set(experienceMode.rawValue, forKey: key("experienceMode")) } }
    @Published var jumpCameraFps: Int {
        didSet { defaults.set(jumpCameraFps, forKey: key("jumpCameraFps")) }
    }
    @Published var encoderCameraFps: Int {
        didSet { defaults.set(encoderCameraFps, forKey: key("encoderCameraFps")) }
    }
    @Published var markMovementStart: Bool {
        didSet { defaults.set(markMovementStart, forKey: key("markMovementStart")) }
    }
    static let plateRangeCm = 10.0...60.0
    static let defaultLoadRangeKg = 0.0...500.0
    static let dropHeightRangeCm = 1.0...200.0
    @Published var plateDiameterCm: Double {
        didSet { defaults.set(plateDiameterCm, forKey: key("plateDiameterCm")) }
    }
    @Published var anglesEdgeSnapEnabled: Bool {
        didSet { defaults.set(anglesEdgeSnapEnabled, forKey: key("anglesEdgeSnapEnabled")) }
    }
    @Published var lastJumpProtocol: SavedProtocol {
        didSet {
            let safe = TemporalJumpDraft.supportedProtocols.contains(lastJumpProtocol) ? lastJumpProtocol : .cmj
            defaults.set(safe.rawValue, forKey: key("lastJumpProtocol"))
        }
    }
    @Published var lastDropHeightCm: Double? {
        didSet {
            if let value = lastDropHeightCm, value.isFinite, Self.dropHeightRangeCm.contains(value) {
                defaults.set(value, forKey: key("lastDropHeightCm"))
            } else {
                defaults.removeObject(forKey: key("lastDropHeightCm"))
            }
        }
    }
    @Published var lastEncoderExercise: EncoderExercise {
        didSet { defaults.set(lastEncoderExercise.rawValue, forKey: key("lastEncoderExercise")) }
    }
    @Published var encoderDefaultLoadsKg: [EncoderExercise: Double] {
        didSet {
            for exercise in EncoderExercise.allCases {
                let value = encoderDefaultLoadsKg[exercise] ?? 0
                defaults.set(value, forKey: key("encoderDefaultLoad.\(exercise.rawValue)"))
            }
        }
    }
    @Published var liveEncoderAlertConfig: LiveEncoderAlertConfig {
        didSet {
            if let data = try? JSONEncoder().encode(liveEncoderAlertConfig) {
                defaults.set(data, forKey: key("liveEncoderAlertConfig"))
            }
        }
    }
    private let defaults: UserDefaults
    private let namespace: String
    private func key(_ name: String) -> String { "openjump.apple.\(namespace).\(name)" }

    /// Once the user has saved work, clearing history should not restart onboarding.
    func shouldShowHomeDemo(hasJumps: Bool?, hasEncoderSessions: Bool?) -> Bool {
        let retired = key("homeDemoRetired")
        guard !defaults.bool(forKey: retired) else { return false }
        if hasJumps == true || hasEncoderSessions == true {
            defaults.set(true, forKey: retired)
            return false
        }
        // A failed history query is not evidence that the user is new.
        return hasJumps == false && hasEncoderSessions == false
    }

    public init(defaults: UserDefaults = .standard, namespace: String = "preferences") {
        self.defaults = defaults; self.namespace = namespace
        let prefix = "openjump.apple.\(namespace)."
        // Independent Jump/Encoder capture rates, mirroring Android
        // RecordingFpsPolicy: fresh Jumps default to 240 and Encoder to 60;
        // one-time migration seeds a pre-existing single stored rate into
        // both fields before explicit choices make them independent.
        let splitDoneKey = prefix + "recordingFpsSplitDone"
        let splitDone = defaults.bool(forKey: splitDoneKey)
        let jumpFpsKey = prefix + "jumpCameraFps"
        let encoderFpsKey = prefix + "encoderCameraFps"
        let storedJump: Int? = defaults.object(forKey: jumpFpsKey) != nil
            ? defaults.integer(forKey: jumpFpsKey) : nil
        let storedEncoder: Int? = defaults.object(forKey: encoderFpsKey) != nil
            ? defaults.integer(forKey: encoderFpsKey) : nil
        let resolution = RecordingFpsPolicy.resolveStored(
            jumpRaw: storedJump, encoderRaw: storedEncoder, splitDone: splitDone
        )
        // Persist both sides of the one-time split so a migrated value
        // (including the legacy 120/240 rate) cannot silently revert to the
        // fresh-install default on the next launch.
        if resolution.persistJump { defaults.set(resolution.jumpFps, forKey: jumpFpsKey) }
        if resolution.persistEncoder { defaults.set(resolution.encoderFps, forKey: encoderFpsKey) }
        if resolution.markSplitDone { defaults.set(true, forKey: splitDoneKey) }
        self.jumpCameraFps = resolution.jumpFps
        self.encoderCameraFps = resolution.encoderFps
        self.markMovementStart = defaults.bool(forKey: prefix + "markMovementStart")
        let diameter = defaults.double(forKey: prefix + "plateDiameterCm")
        self.plateDiameterCm = Self.plateRangeCm.contains(diameter) ? diameter : 45
        let edgeSnapKey = prefix + "anglesEdgeSnapEnabled"
        if defaults.object(forKey: edgeSnapKey) != nil {
            self.anglesEdgeSnapEnabled = defaults.bool(forKey: edgeSnapKey)
        } else if defaults === UserDefaults.standard, defaults.object(forKey: "angles.edgeSnapEnabled") != nil {
            let legacySnap = defaults.bool(forKey: "angles.edgeSnapEnabled")
            self.anglesEdgeSnapEnabled = legacySnap
            defaults.set(legacySnap, forKey: edgeSnapKey)
        } else {
            self.anglesEdgeSnapEnabled = true
        }
        let storedProto = SavedProtocol(rawValue: defaults.string(forKey: prefix + "lastJumpProtocol") ?? "")
        self.lastJumpProtocol = storedProto.flatMap {
            TemporalJumpDraft.supportedProtocols.contains($0) ? $0 : nil
        } ?? .cmj
        if let rawDrop = defaults.object(forKey: prefix + "lastDropHeightCm") as? NSNumber {
            let value = rawDrop.doubleValue
            self.lastDropHeightCm = (value.isFinite && Self.dropHeightRangeCm.contains(value)) ? value : nil
        } else {
            self.lastDropHeightCm = nil
        }
        self.lastEncoderExercise = EncoderExercise(rawValue: defaults.string(forKey: prefix + "lastEncoderExercise") ?? "") ?? .squat
        var loadedDefaults: [EncoderExercise: Double] = [:]
        for exercise in EncoderExercise.allCases {
            let raw = defaults.double(forKey: prefix + "encoderDefaultLoad.\(exercise.rawValue)")
            loadedDefaults[exercise] = (raw.isFinite && Self.defaultLoadRangeKg.contains(raw)) ? raw : 0
        }
        self.encoderDefaultLoadsKg = loadedDefaults
        if let data = defaults.data(forKey: prefix + "liveEncoderAlertConfig"),
           let decoded = try? JSONDecoder().decode(LiveEncoderAlertConfig.self, from: data),
           (try? decoded.validate()) != nil {
            self.liveEncoderAlertConfig = decoded
        } else {
            self.liveEncoderAlertConfig = LiveEncoderAlertConfig()
        }
        self.guideModel = GuideAthleteModel(rawValue: defaults.string(forKey: prefix + "guideModel") ?? "") ?? .mixed
        self.theme = ThemeMode(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).theme") ?? "") ?? .system
        self.language = AppLanguage(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).language") ?? "") ?? .system
        self.selectedAthleteID = defaults.string(forKey: "openjump.apple.\(namespace).athlete").flatMap(UUID.init(uuidString:))
        self.colorblindMode = defaults.bool(forKey: "openjump.apple.\(namespace).colorblindMode")
        self.reportOrganizationName = defaults.string(forKey: prefix + "reportOrganizationName") ?? ""
        self.reportCoachName = defaults.string(forKey: prefix + "reportCoachName") ?? ""
        self.reportVisualStyle = ReportVisualStyle(rawValue: defaults.string(forKey: prefix + "reportVisualStyle") ?? "") ?? .modern
        let backupTimestamp = defaults.double(forKey: prefix + "lastBackupCreatedAt")
        self.lastBackupCreatedAt = backupTimestamp > 0 ? Date(timeIntervalSince1970: backupTimestamp) : nil
        self.hasSeenOnboarding = defaults.bool(forKey: "openjump.apple.\(namespace).hasSeenOnboarding")
        self.experienceMode = ExperienceMode(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).experienceMode") ?? "") ?? .personal
        let shortLength = ShortLengthUnit(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).shortLength") ?? "") ?? .cm
        let horizontalDistance = HorizontalDistanceUnit(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).horizontalDistance") ?? "") ?? .meters
        let encoderDisplacement: EncoderDisplacementUnit
        if let rawDisp = defaults.string(forKey: "openjump.apple.\(namespace).encoderDisplacement"),
           let parsedDisp = EncoderDisplacementUnit(rawValue: rawDisp) {
            encoderDisplacement = parsedDisp
        } else {
            // Preserve existing Metric / US Customary presets when migrating.
            encoderDisplacement = shortLength == .inches ? .inches : .centimeters
        }
        let loadedUnits = UnitProfile(
            shortLength: shortLength,
            horizontalDistance: horizontalDistance,
            encoderDisplacement: encoderDisplacement,
            mass: MassUnit(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).mass") ?? "") ?? .kilograms,
            speed: SpeedUnit(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).speed") ?? "") ?? .metersPerSecond,
            timing: TimingUnit(rawValue: defaults.string(forKey: "openjump.apple.\(namespace).timing") ?? "") ?? .milliseconds)
        self.units = loadedUnits
        if let rawShort = defaults.string(forKey: prefix + "lastCustomUnits.shortLength"),
           let cShort = ShortLengthUnit(rawValue: rawShort),
           let cHoriz = HorizontalDistanceUnit(rawValue: defaults.string(forKey: prefix + "lastCustomUnits.horizontalDistance") ?? ""),
           let cDisp = EncoderDisplacementUnit(rawValue: defaults.string(forKey: prefix + "lastCustomUnits.encoderDisplacement") ?? ""),
           let cMass = MassUnit(rawValue: defaults.string(forKey: prefix + "lastCustomUnits.mass") ?? ""),
           let cSpeed = SpeedUnit(rawValue: defaults.string(forKey: prefix + "lastCustomUnits.speed") ?? ""),
           let cTiming = TimingUnit(rawValue: defaults.string(forKey: prefix + "lastCustomUnits.timing") ?? "") {
            let candidate = UnitProfile(
                shortLength: cShort,
                horizontalDistance: cHoriz,
                encoderDisplacement: cDisp,
                mass: cMass,
                speed: cSpeed,
                timing: cTiming
            )
            self.lastCustomUnits = candidate.preset == .custom ? candidate : nil
        } else {
            self.lastCustomUnits = loadedUnits.preset == .custom ? loadedUnits : nil
        }
    }
    public var effectiveLocale: Locale {
        if let id = language.localeIdentifier {
            return Locale(identifier: id)
        }
        if let preferred = Bundle.preferredLocalizations(from: AppText.supported, forPreferences: Locale.preferredLanguages).first,
           Locale.current.language.languageCode?.identifier != preferred.split(separator: "-").first.map(String.init) {
            return Locale(identifier: preferred)
        }
        return .current
    }
    public func resolvedActiveAthleteID(in roster: [Athlete]) -> UUID? {
        if let selectedAthleteID,
           roster.contains(where: { $0.id == selectedAthleteID && $0.archivedAt == nil }) {
            return selectedAthleteID
        }
        let active = roster.filter { $0.archivedAt == nil }
        return active.count == 1 ? active[0].id : nil
    }
    public func resolveActiveAthlete(in roster: [Athlete]) -> UUID? {
        if let selectedAthleteID {
            guard roster.contains(where: { $0.id == selectedAthleteID && $0.archivedAt == nil }) else {
                self.selectedAthleteID = nil
                return nil
            }
            return selectedAthleteID
        }
        let active = roster.filter { $0.archivedAt == nil }
        guard active.count == 1 else { return nil }
        selectedAthleteID = active[0].id
        return active[0].id
    }
    func defaultLoadKg(for exercise: EncoderExercise) -> Double {
        encoderDefaultLoadsKg[exercise] ?? 0
    }
    func setDefaultLoadKg(_ kg: Double, for exercise: EncoderExercise) {
        let clamped = (kg.isFinite && kg >= 0) ? min(kg, Self.defaultLoadRangeKg.upperBound) : 0
        encoderDefaultLoadsKg[exercise] = clamped
    }
    func resetEncoderDefaultLoads() {
        var zeroed: [EncoderExercise: Double] = [:]
        for exercise in EncoderExercise.allCases { zeroed[exercise] = 0 }
        encoderDefaultLoadsKg = zeroed
    }
    public func selectPreset(_ preset: UnitPreset) {
        if preset == .metric { units = .metric }
        else if preset == .unitedStates { units = .unitedStates }
    }
    private func persistUnits() {
        defaults.set(units.shortLength.rawValue, forKey: key("shortLength"))
        defaults.set(units.horizontalDistance.rawValue, forKey: key("horizontalDistance"))
        defaults.set(units.encoderDisplacement.rawValue, forKey: key("encoderDisplacement"))
        defaults.set(units.mass.rawValue, forKey: key("mass")); defaults.set(units.speed.rawValue, forKey: key("speed"))
        defaults.set(units.timing.rawValue, forKey: key("timing"))
    }
    private func persistLastCustomUnits() {
        guard let custom = lastCustomUnits else {
            for field in ["shortLength", "horizontalDistance", "encoderDisplacement", "mass", "speed", "timing"] {
                defaults.removeObject(forKey: key("lastCustomUnits.\(field)"))
            }
            return
        }
        defaults.set(custom.shortLength.rawValue, forKey: key("lastCustomUnits.shortLength"))
        defaults.set(custom.horizontalDistance.rawValue, forKey: key("lastCustomUnits.horizontalDistance"))
        defaults.set(custom.encoderDisplacement.rawValue, forKey: key("lastCustomUnits.encoderDisplacement"))
        defaults.set(custom.mass.rawValue, forKey: key("lastCustomUnits.mass"))
        defaults.set(custom.speed.rawValue, forKey: key("lastCustomUnits.speed"))
        defaults.set(custom.timing.rawValue, forKey: key("lastCustomUnits.timing"))
    }
}
#endif
