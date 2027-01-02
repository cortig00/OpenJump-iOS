import Foundation

/// Persisted multi-frame angle analysis format identifier.
public let angleAnalysisV2Format = "ANGLE_MULTI_FRAME_V1"

/// One persisted angle mark inside a frozen frame. Coordinates are
/// presentation pixels; the frame validates bounds and measurability.
public struct SavedAngleMark: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ordinal: Int
    public let name: String
    public let colorArgb: Int32
    public let visible: Bool
    public let pointAX: Double
    public let pointAY: Double
    public let pointBX: Double
    public let pointBY: Double
    public let pointCX: Double
    public let pointCY: Double

    public init(
        id: UUID = UUID(),
        ordinal: Int,
        name: String,
        colorArgb: Int32,
        visible: Bool,
        pointAX: Double,
        pointAY: Double,
        pointBX: Double,
        pointBY: Double,
        pointCX: Double,
        pointCY: Double
    ) throws {
        guard ordinal >= 0,
              Int32(exactly: ordinal) != nil,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.contains("\0"),
              AngleMarkNameContract.fits(name),
              [pointAX, pointAY, pointBX, pointBY, pointCX, pointCY].allSatisfy(\.isFinite) else {
            throw StoreError.invalidMeasurement
        }
        self.id = id
        self.ordinal = ordinal
        self.name = name
        self.colorArgb = colorArgb
        self.visible = visible
        self.pointAX = pointAX
        self.pointAY = pointAY
        self.pointBX = pointBX
        self.pointBY = pointBY
        self.pointCX = pointCX
        self.pointCY = pointCY
    }

    /// The mark as geometry markers (vertex B).
    public var markers: AngleMarkers {
        AngleMarkers(
            a: AnglePoint(x: pointAX, y: pointAY),
            b: AnglePoint(x: pointBX, y: pointBY),
            c: AnglePoint(x: pointCX, y: pointCY)
        )
    }
}

/// One persisted frozen frame of an angle analysis, with its image
/// metadata (key into `PrivateAngleImageStore`) and marks.
public struct SavedAngleFrame: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ordinal: Int
    public let assignedFrameIndex: Int
    public let reportedFrameIndex: Int?
    public let assignedPtsUs: Int64
    public let reportedPtsUs: Int64?
    public let encodedWidth: Int
    public let encodedHeight: Int
    public let presentationWidth: Int
    public let presentationHeight: Int
    public let rotationDegrees: Int
    public let geometryVersion: Int
    public let imageKey: String
    public let imageWidth: Int
    public let imageHeight: Int
    public let imageByteCount: Int64
    public let imageSha256: String
    public let imageMimeType: String
    public let marks: [SavedAngleMark]

    public init(
        id: UUID = UUID(),
        ordinal: Int,
        assignedFrameIndex: Int,
        reportedFrameIndex: Int? = nil,
        assignedPtsUs: Int64,
        reportedPtsUs: Int64? = nil,
        encodedWidth: Int,
        encodedHeight: Int,
        presentationWidth: Int,
        presentationHeight: Int,
        rotationDegrees: Int,
        geometryVersion: Int,
        imageKey: String,
        imageWidth: Int,
        imageHeight: Int,
        imageByteCount: Int64,
        imageSha256: String,
        imageMimeType: String = "image/png",
        marks: [SavedAngleMark]
    ) throws {
        guard ordinal >= 0, Int32(exactly: ordinal) != nil,
              assignedFrameIndex >= 0, Int32(exactly: assignedFrameIndex) != nil,
              reportedFrameIndex.map({ $0 >= 0 && Int32(exactly: $0) != nil }) ?? true,
              assignedPtsUs >= 0,
              reportedPtsUs.map({ $0 >= 0 }) ?? true,
              encodedWidth > 0, Int32(exactly: encodedWidth) != nil,
              encodedHeight > 0, Int32(exactly: encodedHeight) != nil,
              presentationWidth > 0, Int32(exactly: presentationWidth) != nil,
              presentationHeight > 0, Int32(exactly: presentationHeight) != nil,
              [0, 90, 180, 270].contains(rotationDegrees),
              geometryVersion >= 1, Int32(exactly: geometryVersion) != nil,
              imageWidth > 0, Int32(exactly: imageWidth) != nil,
              imageHeight > 0, Int32(exactly: imageHeight) != nil,
              imageByteCount > 0,
              imageMimeType == "image/png",
              Self.isValidImageKey(imageKey),
              Self.isLowercaseHexSHA256(imageSha256) else {
            throw StoreError.invalidMeasurement
        }
        // Consecutive mark ordinals 0..<count, in-bounds finite points,
        // and every triple measurable.
        let sortedMarks = marks.sorted { $0.ordinal < $1.ordinal }
        guard sortedMarks.map(\.ordinal) == Array(0..<sortedMarks.count) else {
            throw StoreError.invalidMeasurement
        }
        let maxX = Double(presentationWidth - 1)
        let maxY = Double(presentationHeight - 1)
        for mark in sortedMarks {
            let points = [
                AnglePoint(x: mark.pointAX, y: mark.pointAY),
                AnglePoint(x: mark.pointBX, y: mark.pointBY),
                AnglePoint(x: mark.pointCX, y: mark.pointCY),
            ]
            guard points.allSatisfy({ $0.x >= 0 && $0.x <= maxX && $0.y >= 0 && $0.y <= maxY }),
                  case .measured = AngleGeometry.measure(markers: mark.markers) else {
                throw StoreError.invalidMeasurement
            }
        }
        self.id = id
        self.ordinal = ordinal
        self.assignedFrameIndex = assignedFrameIndex
        self.reportedFrameIndex = reportedFrameIndex
        self.assignedPtsUs = assignedPtsUs
        self.reportedPtsUs = reportedPtsUs
        self.encodedWidth = encodedWidth
        self.encodedHeight = encodedHeight
        self.presentationWidth = presentationWidth
        self.presentationHeight = presentationHeight
        self.rotationDegrees = rotationDegrees
        self.geometryVersion = geometryVersion
        self.imageKey = imageKey
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.imageByteCount = imageByteCount
        self.imageSha256 = imageSha256
        self.imageMimeType = imageMimeType
        self.marks = sortedMarks
    }

    /// Opaque store keys are canonical lowercase UUID + ".png".
    static func isValidImageKey(_ key: String) -> Bool {
        guard key.hasSuffix(".png") else { return false }
        let stem = String(key.dropLast(4))
        return isCanonicalMobilityId(stem)
    }

    static func isLowercaseHexSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (0x30...0x39).contains($0) || (0x61...0x66).contains($0)
        }
    }
}

/// A persisted multi-frame angle analysis (`ANGLE_MULTI_FRAME_V1`).
public struct SavedAngleAnalysis: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let analysisFormat: String
    public let sessionKey: String
    public let ownerID: UUID?
    public let createdAt: Date
    public let updatedAt: Date
    public let revision: Int
    public let frames: [SavedAngleFrame]
    /// Clinical preset selected when the analysis was saved. `nil` means a
    /// legacy row/backup: effective reading falls back to direct.
    public let readingPreset: AngleClinicalPreset?
    /// Frozen formula mapping. Stored separately from the preset so future
    /// preset-catalog changes cannot silently alter historical readings.
    public let readingFormula: AngleReadingFormula?
    /// Stable placement-template identifier, if a template was used. Stored as
    /// text to remain forward-compatible with newer template catalogs
    /// (built-in key or `custom:<uuid>`).
    public let placementTemplateKey: String?
    /// Optional training side (P2-8). `nil` = not specified; never inferred.
    public let side: AngleBodySide?
    /// Optional revision-chain origin session key (P2-8). First save sets it to
    /// the effective session key; later revisions retain it so trends collapse
    /// revisions of one session while legacy rows (nil) stay separate.
    public let originSessionKey: String?

    public init(
        id: UUID = UUID(),
        analysisFormat: String = angleAnalysisV2Format,
        sessionKey: String,
        ownerID: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        revision: Int = 0,
        frames: [SavedAngleFrame],
        readingPreset: AngleClinicalPreset? = nil,
        readingFormula: AngleReadingFormula? = nil,
        placementTemplateKey: String? = nil,
        side: AngleBodySide? = nil,
        originSessionKey: String? = nil
    ) throws {
        guard analysisFormat == angleAnalysisV2Format,
              !sessionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              sessionKey.count <= 240, !sessionKey.contains("\0"),
              createdAt.timeIntervalSince1970.isFinite,
              (updatedAt ?? createdAt).timeIntervalSince1970.isFinite,
              revision >= 0, Int32(exactly: revision) != nil,
              Self.isValidPlacementTemplateKey(placementTemplateKey),
              Self.isValidOriginSessionKey(originSessionKey),
              !frames.isEmpty else {
            throw StoreError.invalidMeasurement
        }
        let sortedFrames = frames.sorted { $0.ordinal < $1.ordinal }
        let allMarkIDs = sortedFrames.flatMap { $0.marks.map(\.id) }
        guard sortedFrames.map(\.ordinal) == Array(0..<sortedFrames.count),
              Set(sortedFrames.map(\.id)).count == sortedFrames.count,
              Set(sortedFrames.map(\.imageKey)).count == sortedFrames.count,
              Set(allMarkIDs).count == allMarkIDs.count else {
            throw StoreError.invalidMeasurement
        }
        self.id = id
        self.analysisFormat = analysisFormat
        self.sessionKey = sessionKey
        self.ownerID = ownerID
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.revision = revision
        self.frames = sortedFrames
        self.readingPreset = readingPreset
        self.readingFormula = readingFormula
        self.placementTemplateKey = placementTemplateKey
        self.side = side
        self.originSessionKey = originSessionKey
    }

    public var effectivePreset: AngleClinicalPreset {
        readingPreset ?? .direct
    }

    /// Numerical reading formula used for every frame of this analysis. The
    /// explicit frozen formula wins; otherwise a persisted preset supplies it,
    /// and legacy data falls back to direct.
    public var effectiveFormula: AngleReadingFormula {
        readingFormula ?? readingPreset?.formula ?? .direct
    }

    public var effectivePlacementTemplate: AnglePlacementTemplate? {
        placementTemplateKey.flatMap(AnglePlacementTemplate.fromKeyOrNil)
    }

    /// Localization key for a title that never mislabels a formula-only or
    /// frozen-formula-mismatch record as a clinical preset.
    public var displayTitleKey: String {
        if let preset = readingPreset, let formula = readingFormula, formula != preset.formula {
            return "angles.formula.\(formula.rawValue)"
        }
        if let template = effectivePlacementTemplate, template != .free {
            if let preset = readingPreset {
                if template.suggestedPreset == preset { return template.titleKey }
            } else if readingFormula == nil || readingFormula == template.readingFormula {
                return template.titleKey
            }
        }
        if let preset = readingPreset {
            return preset.titleKey
        }
        if let formula = readingFormula, formula != .direct {
            return "angles.formula.\(formula.rawValue)"
        }
        return AngleClinicalPreset.direct.titleKey
    }

    /// CSV identifier: preserve an explicitly stored preset; legacy
    /// nil/nil records keep the historical `direct` marker, while formula-only
    /// records emit an empty cell rather than fabricating a preset.
    public var csvPresetValue: String {
        if let readingPreset { return readingPreset.rawValue }
        return readingFormula == nil ? "direct" : ""
    }

    public var csvFormulaValue: String { effectiveFormula.rawValue }

    private static func isValidPlacementTemplateKey(_ key: String?) -> Bool {
        guard let key else { return true }
        guard !key.isEmpty, key.utf8.count <= 256 else { return false }
        return key.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    private static func isValidOriginSessionKey(_ key: String?) -> Bool {
        guard let key else { return true }
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              key.count <= 240, !key.contains("\0") else { return false }
        return true
    }
}
