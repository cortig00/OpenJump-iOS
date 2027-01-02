import Foundation

/// Mapping between mobility tests and Angle Studio placement templates, plus
/// the session-key convention that links a saved angle analysis to a mobility
/// evaluation. Pure Core: no persistence or UI; existing mobility rows and
/// analyses remain untouched, so old data is fully backward compatible.
public enum MobilityAngleLink {
    /// Session-key prefix identifying an angle analysis linked to a mobility
    /// evaluation. Full key format: `mobility:<evaluation-uuid>#<nonce-uuid>`
    /// (exactly two UUIDs separated by one `#`), where the nonce keeps
    /// repeated/revised saves on distinct analysis IDs. Keys with a missing,
    /// empty, non-UUID or extra suffix are not treated as linked.
    public static let sessionKeyPrefix = "mobility:"

    /// Deterministic session key carrying the evaluation identity. The nonce
    /// distinguishes analyses/revisions without changing the linked
    /// evaluation; the full key stays far below SavedAngleAnalysis's 240-char
    /// limit.
    public static func sessionKey(evaluationID: UUID, nonce: UUID = UUID()) -> String {
        "\(sessionKeyPrefix)\(evaluationID.uuidString)#\(nonce.uuidString)"
    }

    /// Extracts the linked mobility evaluation ID from an angle analysis
    /// session key. Returns nil for ordinary/random keys, a missing/empty/
    /// non-UUID evaluation or nonce, extra `#` segments, or malformed UUIDs.
    public static func evaluationID(fromSessionKey sessionKey: String) -> UUID? {
        guard sessionKey.hasPrefix(sessionKeyPrefix) else { return nil }
        let remainder = sessionKey.dropFirst(sessionKeyPrefix.count)
        let parts = remainder.split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].count == 36, parts[1].count == 36,
              let id = UUID(uuidString: String(parts[0])),
              UUID(uuidString: String(parts[1])) != nil else { return nil }
        return id
    }

    /// True when the session key carries a syntactically valid mobility link.
    public static func isMobilityLinked(sessionKey: String) -> Bool {
        evaluationID(fromSessionKey: sessionKey) != nil
    }

    /// Placement template for a mobility test. Mirrors the Android
    /// `anglePlacementTemplateForMobility` mapping; every current mobility
    /// test has a template.
    public static func template(for test: MobilityTest) -> AnglePlacementTemplate {
        switch test {
        case .ankleLunge: return .ankleDorsiflexion
        case .hipFlexion: return .hipFlexion
        case .shoulderFlexion: return .shoulderFlexion
        case .kneeFlexion: return .kneeFlexion
        case .kneeExtension: return .kneeExtension
        case .kneeAke9090: return .kneeAke9090
        case .shoulderAbduction: return .shoulderAbduction
        case .elbowFlexion: return .elbowFlexion
        case .elbowExtension: return .elbowExtension
        case .hipInternalRotation: return .hipInternalRotation
        case .hipExternalRotation: return .hipExternalRotation
        case .anklePlantarflexion: return .anklePlantarflexion
        case .hipAbduction: return .hipAbduction
        case .shoulderExternalRotation: return .shoulderExternalRotation
        case .shoulderInternalRotation: return .shoulderInternalRotation
        case .modifiedThomas: return .modifiedThomas
        case .elyTest: return .elyTest
        }
    }

    /// Mobility test whose guide matches `template`, or nil for `free` and
    /// cervical templates (not part of the mobility catalog).
    public static func test(for template: AnglePlacementTemplate) -> MobilityTest? {
        switch template {
        case .free, .cervicalFlexion, .cervicalExtension:
            return nil
        case .ankleDorsiflexion: return .ankleLunge
        case .hipFlexion: return .hipFlexion
        case .shoulderFlexion: return .shoulderFlexion
        case .kneeFlexion: return .kneeFlexion
        case .kneeExtension: return .kneeExtension
        case .kneeAke9090: return .kneeAke9090
        case .shoulderAbduction: return .shoulderAbduction
        case .elbowFlexion: return .elbowFlexion
        case .elbowExtension: return .elbowExtension
        case .hipInternalRotation: return .hipInternalRotation
        case .hipExternalRotation: return .hipExternalRotation
        case .anklePlantarflexion: return .anklePlantarflexion
        case .hipAbduction: return .hipAbduction
        case .shoulderExternalRotation: return .shoulderExternalRotation
        case .shoulderInternalRotation: return .shoulderInternalRotation
        case .modifiedThomas: return .modifiedThomas
        case .elyTest: return .elyTest
        }
    }

    /// Saved analyses whose session key links them to `evaluation`, for the
    /// same owner (an unowned legacy analysis never links), oldest first with
    /// deterministic UUID tie-break.
    public static func linkedAnalyses(
        for evaluation: SavedMobilityEvaluation,
        analyses: [SavedAngleAnalysis]
    ) -> [SavedAngleAnalysis] {
        analyses.filter { analysis in
            analysis.ownerID == evaluation.ownerID
                && evaluationID(fromSessionKey: analysis.sessionKey) == evaluation.id
        }.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Number of linked **frames** containing at least one measurable angle,
    /// keyed by evaluation ID, for history badges (matches the frame rows
    /// shown in detail). One pass over analyses parses each session key once
    /// and groups by (evaluation ID, matching owner), avoiding per-evaluation
    /// reconstruction/clinical math. Evaluations without linked frames are
    /// absent.
    public static func linkedFrameCounts(
        evaluations: [SavedMobilityEvaluation],
        analyses: [SavedAngleAnalysis]
    ) -> [UUID: Int] {
        let evaluationsByID = Dictionary(
            evaluations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var counts: [UUID: Int] = [:]
        for analysis in analyses {
            guard let owner = analysis.ownerID,
                  let evaluationID = evaluationID(fromSessionKey: analysis.sessionKey),
                  let evaluation = evaluationsByID[evaluationID],
                  evaluation.ownerID == owner else { continue }
            var validFrames = 0
            for frame in analysis.frames {
                let measurable = frame.marks.contains { mark in
                    if case .measured = AngleGeometry.measure(markers: mark.markers) {
                        return true
                    }
                    return false
                }
                if measurable { validFrames += 1 }
            }
            if validFrames > 0 {
                counts[evaluationID, default: 0] += validFrames
            }
        }
        return counts
    }

    /// Read-only linked reference frames/angles for a mobility evaluation,
    /// reconstructed from frozen saved analyses. Clinical readings use each
    /// analysis's frozen `effectiveFormula` (never a recomputed template), and
    /// frames without a finite measured angle are skipped. Returned values are
    /// reference-only: they never modify or replace the evaluation's mobility
    /// readings.
    public static func linkedFrames(
        for evaluation: SavedMobilityEvaluation,
        analyses: [SavedAngleAnalysis],
        templates: [AngleCustomTemplate] = []
    ) -> [LinkedMobilityAngleFrame] {
        let catalog = AngleTemplateCatalog(templates: templates)
        var frames: [LinkedMobilityAngleFrame] = []
        for analysis in linkedAnalyses(for: evaluation, analyses: analyses) {
            for frame in analysis.frames {
                var angles: [LinkedMobilityAngle] = []
                for (markIndex, mark) in frame.marks.enumerated() {
                    let markers = AngleMarkers(
                        a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                        b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                        c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                    )
                    guard case .measured(let raw) = AngleGeometry.measure(markers: markers),
                          raw.isFinite else { continue }
                    let clinical = AngleClinicalMath.evaluate(
                        markers: markers,
                        rawInteriorDegrees: raw,
                        formula: analysis.effectiveFormula
                    )
                    guard clinical.displayDegrees.isFinite,
                          clinical.mobilityValue.isFinite else { continue }
                    // Persisted mark identity is its mark ordinal; keep a
                    // stable per-frame list position for SwiftUI identity.
                    let angle = LinkedMobilityAngle(
                        ordinal: markIndex,
                        name: mark.name,
                        rawInteriorDegrees: raw,
                        displayDegrees: clinical.displayDegrees,
                        mobilityValue: clinical.mobilityValue,
                        qualifier: clinical.qualifier
                    )
                    angles.append(angle)
                }
                guard !angles.isEmpty else { continue }
                let resolved = catalog.resolve(analysis: analysis)
                var resolvedTitle: String?
                var missingCustomTemplate = false
                switch resolved {
                case .custom(let custom): resolvedTitle = custom.name
                case .missingCustom: missingCustomTemplate = true
                case .builtIn, .none: break
                }
                frames.append(LinkedMobilityAngleFrame(
                    id: "\(analysis.id.uuidString)-\(frame.id.uuidString)",
                    analysisID: analysis.id,
                    analysisCreatedAt: analysis.createdAt,
                    analysisRevision: analysis.revision,
                    displayTitleKey: analysis.displayTitleKey,
                    sessionKey: analysis.sessionKey,
                    frameID: frame.id,
                    frameOrdinal: frame.ordinal,
                    assignedFrameIndex: frame.assignedFrameIndex,
                    assignedPtsUs: frame.assignedPtsUs,
                    imageKey: frame.imageKey,
                    imageSha256: frame.imageSha256,
                    imageByteCount: frame.imageByteCount,
                    imageWidth: frame.imageWidth,
                    imageHeight: frame.imageHeight,
                    angles: angles,
                    resolvedCustomTitle: resolvedTitle,
                    isCustomTemplateMissing: missingCustomTemplate
                ))
            }
        }
        return frames
    }
}

/// One reference angle measured in a linked analysis frame, with the clinical
/// reading computed under the analysis's frozen formula.
public struct LinkedMobilityAngle: Equatable, Sendable {
    public let ordinal: Int
    public let name: String
    public let rawInteriorDegrees: Double
    public let displayDegrees: Double
    public let mobilityValue: Double
    public let qualifier: AngleClinicalQualifier

    public init(
        ordinal: Int,
        name: String,
        rawInteriorDegrees: Double,
        displayDegrees: Double,
        mobilityValue: Double,
        qualifier: AngleClinicalQualifier
    ) {
        self.ordinal = ordinal
        self.name = name
        self.rawInteriorDegrees = rawInteriorDegrees
        self.displayDegrees = displayDegrees
        self.mobilityValue = mobilityValue
        self.qualifier = qualifier
    }
}

/// One linked frozen frame for display in mobility detail/history. Image bytes
/// are never copied here; the app fetches them from `PrivateAngleImageStore`
/// with the stored key/integrity metadata and the R1 downsample cache.
public struct LinkedMobilityAngleFrame: Equatable, Identifiable, Sendable {
    public let id: String
    public let analysisID: UUID
    public let analysisCreatedAt: Date
    public let analysisRevision: Int
    public let displayTitleKey: String
    public let sessionKey: String
    public let frameID: UUID
    public let frameOrdinal: Int
    public let assignedFrameIndex: Int
    public let assignedPtsUs: Int64
    public let imageKey: String
    public let imageSha256: String
    public let imageByteCount: Int64
    public let imageWidth: Int
    public let imageHeight: Int
    public let angles: [LinkedMobilityAngle]
    /// Literal custom-template name when the linked analysis references a
    /// resolvable custom template; built-ins/unknown keys keep `displayTitleKey`.
    public let resolvedCustomTitle: String?
    /// True when the analysis references a `custom:<uuid>` key absent from the
    /// live catalogue, so the UI can show the “Custom template · preset” fallback.
    public let isCustomTemplateMissing: Bool

    public init(
        id: String,
        analysisID: UUID,
        analysisCreatedAt: Date,
        analysisRevision: Int,
        displayTitleKey: String,
        sessionKey: String,
        frameID: UUID,
        frameOrdinal: Int,
        assignedFrameIndex: Int,
        assignedPtsUs: Int64,
        imageKey: String,
        imageSha256: String,
        imageByteCount: Int64,
        imageWidth: Int,
        imageHeight: Int,
        angles: [LinkedMobilityAngle],
        resolvedCustomTitle: String? = nil,
        isCustomTemplateMissing: Bool = false
    ) {
        self.id = id
        self.analysisID = analysisID
        self.analysisCreatedAt = analysisCreatedAt
        self.analysisRevision = analysisRevision
        self.displayTitleKey = displayTitleKey
        self.sessionKey = sessionKey
        self.frameID = frameID
        self.frameOrdinal = frameOrdinal
        self.assignedFrameIndex = assignedFrameIndex
        self.assignedPtsUs = assignedPtsUs
        self.imageKey = imageKey
        self.imageSha256 = imageSha256
        self.imageByteCount = imageByteCount
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.angles = angles
        self.resolvedCustomTitle = resolvedCustomTitle
        self.isCustomTemplateMissing = isCustomTemplateMissing
    }
}
