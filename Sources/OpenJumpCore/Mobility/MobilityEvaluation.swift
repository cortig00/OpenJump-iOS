import Foundation

/// Mobility protocol version stamped on every persisted evaluation.
public let mobilityProtocolVersion = 1

/// Maximum length (characters) of free-form evaluation notes.
public let maxMobilityNotes = 400

/// Anatomical grouping for browsing/filtering mobility tests.
public enum MobilityRegion: String, Codable, CaseIterable, Equatable, Sendable {
    case ankle = "ANKLE"
    case knee = "KNEE"
    case hip = "HIP"
    case shoulder = "SHOULDER"
    case elbow = "ELBOW"

    public func tests() -> [MobilityTest] {
        MobilityTest.allCases.filter { $0.region == self }
    }
}

/// Bilateral mobility test of the MVP with its declared scale. The scale
/// is a shape budget, not a norm: `maxValue` only bounds what may be
/// stored (0...50 cm for the ankle wall lunge, 0...180 degrees for the
/// goniometry tests). Tests are bilateral — a missing side is `nil`,
/// never imputed from the other side. Faithful port of the Android
/// `MobilityTest` catalog.
public enum MobilityTest: String, Codable, CaseIterable, Equatable, Sendable {
    case ankleLunge = "ANKLE_LUNGE"
    case hipFlexion = "HIP_FLEXION"
    case shoulderFlexion = "SHOULDER_FLEXION"
    case kneeFlexion = "KNEE_FLEXION"
    case kneeExtension = "KNEE_EXTENSION"
    case kneeAke9090 = "KNEE_AKE_90_90"
    case shoulderAbduction = "SHOULDER_ABDUCTION"
    case elbowFlexion = "ELBOW_FLEXION"
    case elbowExtension = "ELBOW_EXTENSION"
    case hipInternalRotation = "HIP_INTERNAL_ROTATION"
    case hipExternalRotation = "HIP_EXTERNAL_ROTATION"
    case anklePlantarflexion = "ANKLE_PLANTARFLEXION"
    case hipAbduction = "HIP_ABDUCTION"
    case shoulderExternalRotation = "SHOULDER_EXTERNAL_ROTATION"
    case shoulderInternalRotation = "SHOULDER_INTERNAL_ROTATION"
    case modifiedThomas = "MODIFIED_THOMAS"
    case elyTest = "ELY_TEST"

    public var maxValue: Double {
        self == .ankleLunge ? 50.0 : 180.0
    }

    public var region: MobilityRegion {
        switch self {
        case .ankleLunge, .anklePlantarflexion: return .ankle
        case .kneeFlexion, .kneeExtension, .kneeAke9090, .elyTest: return .knee
        case .hipFlexion, .hipInternalRotation, .hipExternalRotation, .hipAbduction, .modifiedThomas: return .hip
        case .shoulderFlexion, .shoulderAbduction, .shoulderExternalRotation, .shoulderInternalRotation: return .shoulder
        case .elbowFlexion, .elbowExtension: return .elbow
        }
    }

    public var isAngular: Bool { self != .ankleLunge }

    /// Only finite values inside `0...maxValue` are accepted. `0.0` is an
    /// explicit valid measurement, never a missing side.
    public func accepts(_ value: Double) -> Bool {
        value.isFinite && value >= 0.0 && value <= maxValue
    }
}

/// Default routine for complete evaluations (the user may enable the
/// remaining tests).
public let defaultMobilityRoutine: [MobilityTest] = [.ankleLunge, .hipFlexion, .shoulderFlexion]

/// Owner of an evaluation: the exact (athleteId, athleteCreatedAt) pair.
/// No name or descriptive data is copied, by design.
public struct MobilityOwner: Codable, Equatable, Sendable {
    public let athleteId: Int64
    public let athleteCreatedAt: Int64

    public init(athleteId: Int64, athleteCreatedAt: Int64) {
        self.athleteId = athleteId
        self.athleteCreatedAt = athleteCreatedAt
    }
}

/// One bilateral routine row. Both sides nil is a plan row (test planned,
/// not measured); `0.0` is a real measurement distinct from `nil`.
public struct MobilityReading: Codable, Equatable, Sendable {
    public let test: MobilityTest
    public let left: Double?
    public let right: Double?

    public init(test: MobilityTest, left: Double? = nil, right: Double? = nil) {
        self.test = test
        self.left = left
        self.right = right
    }
}

/// Typed validation failures of a mobility evaluation, with the Kotlin
/// messages preserved.
public enum MobilityValidationError: Error, Equatable, CustomStringConvertible, Sendable {
    case nonCanonicalId
    case invalidOwnerAthleteId
    case invalidOwnerCreatedAt
    case invalidCreatedAt
    case unsupportedProtocolVersion(Int)
    case duplicatedTest(MobilityTest)
    case leftValueOutOfRange(test: MobilityTest, value: Double)
    case rightValueOutOfRange(test: MobilityTest, value: Double)
    case noMeasuredSide
    case notesTooLong(count: Int)

    public var description: String {
        switch self {
        case .nonCanonicalId:
            return "Mobility evaluation id must be a canonical lowercase UUID"
        case .invalidOwnerAthleteId:
            return "Mobility owner athleteId must be positive"
        case .invalidOwnerCreatedAt:
            return "Mobility owner athleteCreatedAt must be positive"
        case .invalidCreatedAt:
            return "Mobility evaluation createdAt must be positive"
        case .unsupportedProtocolVersion(let version):
            return "Unsupported mobility protocol version: \(version)"
        case .duplicatedTest(let test):
            return "Duplicated mobility test: \(test.rawValue)"
        case .leftValueOutOfRange(let test, let value):
            return "Mobility \(test.rawValue) left value out of range: \(value)"
        case .rightValueOutOfRange(let test, let value):
            return "Mobility \(test.rawValue) right value out of range: \(value)"
        case .noMeasuredSide:
            return "Mobility evaluation must contain at least one measured side"
        case .notesTooLong:
            return "Mobility notes exceed \(maxMobilityNotes) characters"
        }
    }
}

/// A mobility evaluation of one athlete at one instant: the full routine
/// with per-side measurements. `validate()` checks the shape contract
/// without repairing anything: it either returns the value unchanged or
/// throws on the first violation.
public struct MobilityEvaluation: Equatable, Sendable {
    public let id: String
    public let owner: MobilityOwner
    public let createdAt: Int64
    public let readings: [MobilityReading]
    public let notes: String
    public let protocolVersion: Int

    public init(
        id: String,
        owner: MobilityOwner,
        createdAt: Int64,
        readings: [MobilityReading],
        notes: String = "",
        protocolVersion: Int = mobilityProtocolVersion
    ) {
        self.id = id
        self.owner = owner
        self.createdAt = createdAt
        self.readings = readings
        self.notes = notes
        self.protocolVersion = protocolVersion
    }

    @discardableResult
    public func validate() throws -> MobilityEvaluation {
        guard isCanonicalMobilityId(id) else {
            throw MobilityValidationError.nonCanonicalId
        }
        guard owner.athleteId > 0 else {
            throw MobilityValidationError.invalidOwnerAthleteId
        }
        guard owner.athleteCreatedAt > 0 else {
            throw MobilityValidationError.invalidOwnerCreatedAt
        }
        guard createdAt > 0 else {
            throw MobilityValidationError.invalidCreatedAt
        }
        guard protocolVersion == mobilityProtocolVersion else {
            throw MobilityValidationError.unsupportedProtocolVersion(protocolVersion)
        }
        var seenTests = Set<MobilityTest>()
        var measuredSides = 0
        for reading in readings {
            guard seenTests.insert(reading.test).inserted else {
                throw MobilityValidationError.duplicatedTest(reading.test)
            }
            if let left = reading.left {
                guard reading.test.accepts(left) else {
                    throw MobilityValidationError.leftValueOutOfRange(test: reading.test, value: left)
                }
                measuredSides += 1
            }
            if let right = reading.right {
                guard reading.test.accepts(right) else {
                    throw MobilityValidationError.rightValueOutOfRange(test: reading.test, value: right)
                }
                measuredSides += 1
            }
        }
        guard measuredSides > 0 else {
            throw MobilityValidationError.noMeasuredSide
        }
        guard notes.count <= maxMobilityNotes else {
            throw MobilityValidationError.notesTooLong(count: notes.count)
        }
        return self
    }

    /// Tests selected in this evaluation's routine (set, order-free).
    public var selectedTests: Set<MobilityTest> {
        Set(readings.map(\.test))
    }
}

/// True only for a canonical lowercase hyphenated UUID (the form of
/// `UUID.uuidString` lowercased).
public func isCanonicalMobilityId(_ id: String) -> Bool {
    guard id.count == 36, let parsed = UUID(uuidString: id) else { return false }
    return parsed.uuidString.lowercased() == id
}

/// The comparable previous evaluation of `current`, or nil: strictly
/// earlier, same exact owner, same protocol version and same selected
/// test set. Ties on `createdAt` resolve to the greater `id`, so the
/// result is deterministic regardless of history order. No values are
/// ever compared or imputed here.
public func previousMobilityEvaluation(
    current: MobilityEvaluation,
    history: [MobilityEvaluation]
) -> MobilityEvaluation? {
    let currentTests = current.selectedTests
    var best: MobilityEvaluation?
    for candidate in history {
        guard candidate.owner == current.owner,
              candidate.protocolVersion == current.protocolVersion,
              candidate.createdAt < current.createdAt,
              candidate.selectedTests == currentTests else { continue }
        if let incumbent = best {
            if candidate.createdAt > incumbent.createdAt ||
                (candidate.createdAt == incumbent.createdAt && candidate.id > incumbent.id) {
                best = candidate
            }
        } else {
            best = candidate
        }
    }
    return best
}

/// Parses a hand-typed measurement for `test` under `locale`'s decimal
/// separator only, or nil when unusable. Strict complete decimal: ASCII
/// digits with at most one separator and digits on both sides; rejects
/// grouping, exponents, signs, non-ASCII digits and blanks. The result
/// must be finite and inside the test scale (never clamped). `"0"`
/// parses to a real `0.0` measurement.
public func parseMobilityInput(text: String, test: MobilityTest, locale: Locale) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let separator = locale.decimalSeparator?.first ?? "."

    var digits = 0
    var separators = 0
    var digitsAfterSeparator = 0
    for character in trimmed {
        if character.isASCIIDigit {
            digits += 1
            if separators > 0 { digitsAfterSeparator += 1 }
        } else if character == separator {
            separators += 1
            if separators > 1 || digits == 0 { return nil }
        } else {
            return nil
        }
    }
    guard digits > 0 else { return nil }
    guard separators == 0 || digitsAfterSeparator > 0 else { return nil }

    let normalized = separator == "." ? trimmed : trimmed.replacingOccurrences(of: String(separator), with: ".")
    guard let value = Double(normalized), value.isFinite else { return nil }
    return test.accepts(value) ? value : nil
}

private extension Character {
    var isASCIIDigit: Bool {
        guard unicodeScalars.count == 1, let scalar = unicodeScalars.first else { return false }
        return (48...57).contains(Int(scalar.value))
    }
}

// MARK: - Codable (explicit nulls preserved; v1 may omit protocolVersion)

extension MobilityEvaluation: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, owner, createdAt, readings, notes, protocolVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        owner = try container.decode(MobilityOwner.self, forKey: .owner)
        createdAt = try container.decode(Int64.self, forKey: .createdAt)
        readings = try container.decode([MobilityReading].self, forKey: .readings)
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        protocolVersion = try container.decodeIfPresent(Int.self, forKey: .protocolVersion)
            ?? mobilityProtocolVersion
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner, forKey: .owner)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(readings, forKey: .readings)
        try container.encode(notes, forKey: .notes)
        try container.encode(protocolVersion, forKey: .protocolVersion)
    }
}

