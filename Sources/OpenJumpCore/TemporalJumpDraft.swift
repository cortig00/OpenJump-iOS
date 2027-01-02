import Foundation

// Shared contract for one manually marked, imported temporal jump. No video URL is persisted.
public enum JumpEventKind: String, Codable, CaseIterable, Sendable {
    case movementStart = "MOVEMENT_START"
    case initialContact = "INITIAL_CONTACT"
    case takeoff = "TAKEOFF"
    case landing = "LANDING"
}

public enum JumpVideoSource: String, Codable, Sendable { case photos = "PHOTOS", files = "FILES", camera = "CAMERA" }
public enum JumpTemporalState: String, Codable, Sendable {
    case unknown = "UNKNOWN"
    case realtimeDeclared = "REALTIME_DECLARED"
}

public enum TemporalJumpError: Error, Equatable {
    case unsupportedProtocol, invalidSetup, incompleteEvents, invalidEvents, realtimeNotDeclared
}

public struct JumpEventMark: Codable, Equatable, Sendable {
    public let kind: JumpEventKind
    public let frameIndex: Int
    public let ptsUs: Int64
    public let previousPtsUs: Int64?
    public let nextPtsUs: Int64?

    public init(kind: JumpEventKind, frameIndex: Int, ptsUs: Int64, previousPtsUs: Int64?, nextPtsUs: Int64?) {
        self.kind = kind
        self.frameIndex = frameIndex
        self.ptsUs = ptsUs
        self.previousPtsUs = previousPtsUs
        self.nextPtsUs = nextPtsUs
    }
}

public struct TemporalJumpDraft: Codable, Equatable, Sendable {
    public let sessionKey: String
    public let ownerID: UUID
    public let protocolKey: SavedProtocol
    public let side: String?
    public let dropHeightCm: Double?
    public let recordedAt: Date
    public var notes: String?
    public let source: JumpVideoSource
    public let sourceFrameCount: Int
    public let sourceOriginUs: Int64
    public var temporalState: JumpTemporalState
    public var events: [JumpEventMark]

    public init(
        sessionKey: String,
        ownerID: UUID,
        protocolKey: SavedProtocol,
        side: String?,
        dropHeightCm: Double?,
        recordedAt: Date,
        notes: String?,
        source: JumpVideoSource,
        sourceFrameCount: Int,
        sourceOriginUs: Int64,
        temporalState: JumpTemporalState,
        events: [JumpEventMark]
    ) {
        self.sessionKey = sessionKey
        self.ownerID = ownerID
        self.protocolKey = protocolKey
        self.side = side
        self.dropHeightCm = dropHeightCm
        self.recordedAt = recordedAt
        self.notes = notes
        self.source = source
        self.sourceFrameCount = sourceFrameCount
        self.sourceOriginUs = sourceOriginUs
        self.temporalState = temporalState
        self.events = events
    }

    public static let supportedProtocols: [SavedProtocol] = [.cmj, .sj, .abalakov, .unilateral, .dropJump]

    /// Events that must be marked before a draft can be calculated/saved.
    /// For countermovement protocols movement start is optional (Slice 2A,
    /// parity with Android `ProtocolCalculator`): takeoff + landing alone
    /// yield flight metrics, and a real movement-start mark additionally
    /// unlocks time-to-takeoff and RSI-mod.
    public static func requiredEvents(for protocolKey: SavedProtocol) -> [JumpEventKind] {
        switch protocolKey {
        case .cmj, .abalakov, .unilateral, .sj: return [.takeoff, .landing]
        case .dropJump: return [.initialContact, .takeoff, .landing]
        default: return []
        }
    }

    /// Events that may be present but are never required.
    public static func optionalEvents(for protocolKey: SavedProtocol) -> [JumpEventKind] {
        switch protocolKey {
        case .cmj, .abalakov, .unilateral: return [.movementStart]
        default: return []
        }
    }

    /// Every event a draft may carry, in canonical marking order. UI shows
    /// these buttons; `requiredEvents` is the minimum gate.
    public static func allOrderedEvents(for protocolKey: SavedProtocol) -> [JumpEventKind] {
        switch protocolKey {
        case .cmj, .abalakov, .unilateral: return [.movementStart, .takeoff, .landing]
        case .sj: return [.takeoff, .landing]
        case .dropJump: return [.initialContact, .takeoff, .landing]
        default: return []
        }
    }

    public func validate() throws {
        guard Self.supportedProtocols.contains(protocolKey) else { throw TemporalJumpError.unsupportedProtocol }
        guard !sessionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              sessionKey.count <= 240, !sessionKey.contains("\0"), recordedAt.timeIntervalSince1970.isFinite,
              (2...250_000).contains(sourceFrameCount), sourceOriginUs >= 0,
              notes.map({ $0.count <= 500 && !$0.contains("\0") }) ?? true else {
            throw TemporalJumpError.invalidSetup
        }
        if protocolKey == .unilateral {
            guard side == "LEFT" || side == "RIGHT" else { throw TemporalJumpError.invalidSetup }
        } else if side != nil { throw TemporalJumpError.invalidSetup }
        if protocolKey == .dropJump {
            guard let dropHeightCm, dropHeightCm.isFinite, dropHeightCm > 0 else { throw TemporalJumpError.invalidSetup }
        } else if dropHeightCm != nil { throw TemporalJumpError.invalidSetup }
        guard temporalState == .realtimeDeclared else { throw TemporalJumpError.realtimeNotDeclared }
        // Countermovement drafts accept exactly the required pair or the
        // full ordered triple (optional movement start present); every
        // other protocol accepts exactly `allOrderedEvents` (== required).
        let eventKinds = events.map(\.kind)
        guard eventKinds == Self.requiredEvents(for: protocolKey)
            || eventKinds == Self.allOrderedEvents(for: protocolKey) else {
            throw TemporalJumpError.incompleteEvents
        }
        for (index, event) in events.enumerated() {
            guard (0..<sourceFrameCount).contains(event.frameIndex), event.ptsUs >= sourceOriginUs,
                  event.previousPtsUs.map({ $0 >= sourceOriginUs && $0 < event.ptsUs }) ?? (event.frameIndex == 0),
                  event.nextPtsUs.map({ $0 > event.ptsUs }) ?? (event.frameIndex == sourceFrameCount - 1),
                  event.frameIndex != 0 || (event.previousPtsUs == nil && event.ptsUs == sourceOriginUs),
                  event.frameIndex != sourceFrameCount - 1 || event.nextPtsUs == nil else {
                throw TemporalJumpError.invalidEvents
            }
            if index > 0 {
                guard events[index - 1].frameIndex < event.frameIndex,
                      events[index - 1].ptsUs < event.ptsUs else { throw TemporalJumpError.invalidEvents }
            }
        }
    }
}

public struct SavedTemporalAnalysis: Equatable, Sendable {
    public let measurementID: UUID
    public let source: JumpVideoSource
    public let sourceFrameCount: Int
    public let sourceOriginUs: Int64
    public let temporalState: JumpTemporalState
    public let analysisVersion: Int
    public let events: [JumpEventMark]
}
