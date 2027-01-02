import Foundation

/// Stable local identity of a frame inside one analysis draft,
/// independent of its visible position. Must be > 0.
public struct AngleFrameId: Equatable, Hashable, Sendable {
    public let value: Int64

    public init(_ value: Int64) throws {
        guard value > 0 else {
            throw AngleContractError("AngleFrameId debe ser > 0, era \(value).")
        }
        self.value = value
    }

    init(uncheckedValue value: Int64) {
        self.value = value
    }
}

/// Opaque reference to a frozen frame image: token + declared anchor.
/// This layer never reads pixels or files and never authenticates the
/// image; the capture adapter must verify content before building it.
public struct AngleFrozenImage: Equatable, Sendable {
    public let token: String
    public let anchor: AngleFrameAnchor

    public init(token: String, anchor: AngleFrameAnchor) throws {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("El token de la imagen congelada no puede estar vacío.")
        }
        self.token = token
        self.anchor = anchor
    }
}

/// One frame of the analysis: stable id, declared anchor, adopted image
/// (if any) and its independent editor. `revision` is session-local and
/// advances with content changes (image/editor/draft discard).
public struct AngleFrameDraft: Equatable, Sendable {
    public let id: AngleFrameId
    public let anchor: AngleFrameAnchor
    public let image: AngleFrozenImage?
    public let editor: AngleEditorState
    public let revision: Int64

    public init(
        id: AngleFrameId,
        anchor: AngleFrameAnchor,
        image: AngleFrozenImage?,
        editor: AngleEditorState,
        revision: Int64
    ) throws {
        guard anchor.sourceIdentity == editor.sourceIdentity else {
            throw AngleContractError("El ancla del fotograma y su editor deben ser de la misma fuente.")
        }
        guard editor.anchor == nil || editor.anchor == anchor else {
            throw AngleContractError("El editor del fotograma solo puede anclarse al frame del propio fotograma.")
        }
        guard image == nil || image?.anchor == anchor else {
            throw AngleContractError("La imagen del fotograma debe declarar el ancla del propio fotograma.")
        }
        guard revision >= 0 else {
            throw AngleContractError("La revisión del fotograma debe ser >= 0, era \(revision).")
        }
        self.id = id
        self.anchor = anchor
        self.image = image
        self.editor = editor
        self.revision = revision
    }

    init(uncheckedId id: AngleFrameId, anchor: AngleFrameAnchor, image: AngleFrozenImage?, editor: AngleEditorState, revision: Int64) {
        self.id = id
        self.anchor = anchor
        self.image = image
        self.editor = editor
        self.revision = revision
    }

    /// True when deleting this frame would lose image, angles or A/B points.
    public var hasData: Bool {
        image != nil || !editor.angles.isEmpty || !editor.draft.points.isEmpty
    }
}

/// Snapshot bounding an async response to source/generation/frame/revision.
public struct AngleDraftExpectation: Equatable, Sendable {
    public let sourceIdentity: String
    public let generation: Int64
    public let frameId: AngleFrameId
    public let revision: Int64

    public init(sourceIdentity: String, generation: Int64, frameId: AngleFrameId, revision: Int64) throws {
        guard !sourceIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("La identidad de la fuente de la expectativa no puede estar vacía.")
        }
        guard revision >= 0 else {
            throw AngleContractError("La revisión esperada debe ser >= 0, era \(revision).")
        }
        self.sourceIdentity = sourceIdentity
        self.generation = generation
        self.frameId = frameId
        self.revision = revision
    }
}

/// Explicit user confirmation for a destructive action; never assumed.
public enum AngleDiscardConfirmation: String, Equatable, Sendable {
    case notConfirmed = "NOT_CONFIRMED"
    case confirmed = "CONFIRMED"
}

/// Which destructive action requires confirmation.
public enum AngleDiscardReason: String, Equatable, Sendable {
    case frameRemoval = "FRAME_REMOVAL"
    case draftWithPoints = "DRAFT_WITH_POINTS"
    case imageReplacement = "IMAGE_REPLACEMENT"
}

public enum AngleAnalysisDraftRejection: Equatable, Sendable {
    case foreignSource(expectedSourceIdentity: String, receivedSourceIdentity: String)
    case staleGeneration(expectedGeneration: Int64, receivedGeneration: Int64)
    case unknownFrame(frameId: AngleFrameId)
    case duplicateFrameId(frameId: AngleFrameId)
    case retiredFrameId(frameId: AngleFrameId)
    case duplicateFrameAnchor(existingFrameId: AngleFrameId, anchor: AngleFrameAnchor)
    case staleFrameRevision(frameId: AngleFrameId, expectedRevision: Int64, actualRevision: Int64)
    case frameAnchorMismatch(frameId: AngleFrameId, expected: AngleFrameAnchor, received: AngleFrameAnchor)
    case imageBoundToOtherFrame(expected: AngleFrameAnchor, received: AngleFrameAnchor)
    case imageAlreadyAdopted(frameId: AngleFrameId)
    case noImageToReplace(frameId: AngleFrameId)
    case imageReplacementBlockedByGeometry(frameId: AngleFrameId, completeAngles: Int, draftPoints: Int)
    case frozenImageAlreadyUsed(token: String, frameId: AngleFrameId)
    case frozenImageRetired(token: String)
    case imageNotAdopted(frameId: AngleFrameId)
    case discardConfirmationRequired(reason: AngleDiscardReason)
    case editorRejected(editorRejection: AngleEditorRejection)
    case invalidFramePosition(requested: Int, frameCount: Int)
}

/// Result of a session operation: new immutable state or typed rejection.
public enum AngleAnalysisDraftOutcome: Equatable, Sendable {
    case applied(state: AngleAnalysisDraftState)
    case rejected(reason: AngleAnalysisDraftRejection)
}

/// Finalization query result: a ready snapshot or every blocker in
/// frame order. Pure query — it never saves or cleans anything.
public enum AngleAnalysisFinalization: Equatable, Sendable {
    case ready(sourceIdentity: String, generation: Int64, frames: [AngleFrameReady])
    case blocked(blockers: [AngleFinalizationBlocker])
}

/// A frame satisfying the finalization contract; no pixels or paths.
public struct AngleFrameReady: Equatable, Sendable {
    public let id: AngleFrameId
    public let anchor: AngleFrameAnchor
    public let image: AngleFrozenImage
    public let angles: [Angle]

    public init(id: AngleFrameId, anchor: AngleFrameAnchor, image: AngleFrozenImage, angles: [Angle]) {
        self.id = id
        self.anchor = anchor
        self.image = image
        self.angles = angles
    }
}

public enum AngleFinalizationBlocker: Equatable, Sendable {
    case noFrames
    case missingImage(frameId: AngleFrameId)
    case noCompleteAngle(frameId: AngleFrameId)
    case pendingDraft(frameId: AngleFrameId, placedPoints: Int)
}

/// Domain draft of an angles analysis: ONE source video and N frozen
/// frames, each with its own `AngleEditorState`. Faithful port of the
/// Android `AngleAnalysisDraftState`: retired frame ids/image tokens are
/// never reused, late responses are bounded by expectation revision,
/// image replacement never moves geometry, and destructive actions
/// require explicit confirmation.
public struct AngleAnalysisDraftState: Equatable, Sendable {
    public let sourceIdentity: String
    public let generation: Int64
    public let frames: [AngleFrameDraft]
    public let activeFrameId: AngleFrameId?

    private let retiredFrameIds: Set<AngleFrameId>
    private let retiredImageTokens: Set<String>
    private let defaults: AngleEditorDefaults

    init(
        sourceIdentity: String,
        generation: Int64,
        frames: [AngleFrameDraft],
        activeFrameId: AngleFrameId?,
        retiredFrameIds: Set<AngleFrameId>,
        retiredImageTokens: Set<String>,
        defaults: AngleEditorDefaults
    ) {
        self.sourceIdentity = sourceIdentity
        self.generation = generation
        self.frames = frames
        self.activeFrameId = activeFrameId
        self.retiredFrameIds = retiredFrameIds
        self.retiredImageTokens = retiredImageTokens
        self.defaults = defaults
    }

    public var frameCount: Int { frames.count }

    public var hasUnsavedData: Bool { frames.contains(where: \.hasData) }

    public func frame(frameId: AngleFrameId) -> AngleFrameDraft? {
        frames.first { $0.id == frameId }
    }

    public func activeFrame() -> AngleFrameDraft? {
        activeFrameId.flatMap { frame(frameId: $0) }
    }

    public func requiresDiscardConfirmation(frameId: AngleFrameId) -> Bool {
        frame(frameId: frameId)?.hasData == true
    }

    public func expectationFor(frameId: AngleFrameId) -> AngleDraftExpectation? {
        guard let current = frame(frameId: frameId) else { return nil }
        return try! AngleDraftExpectation(
            sourceIdentity: sourceIdentity,
            generation: generation,
            frameId: frameId,
            revision: current.revision
        )
    }

    public func addFrame(frameId: AngleFrameId, anchor: AngleFrameAnchor) -> AngleAnalysisDraftOutcome {
        guard anchor.sourceIdentity == sourceIdentity else {
            return .rejected(reason: .foreignSource(
                expectedSourceIdentity: sourceIdentity,
                receivedSourceIdentity: anchor.sourceIdentity
            ))
        }
        guard !retiredFrameIds.contains(frameId) else {
            return .rejected(reason: .retiredFrameId(frameId: frameId))
        }
        guard !frames.contains(where: { $0.id == frameId }) else {
            return .rejected(reason: .duplicateFrameId(frameId: frameId))
        }
        if let sameAnchor = frames.first(where: { $0.anchor == anchor }) {
            return .rejected(reason: .duplicateFrameAnchor(existingFrameId: sameAnchor.id, anchor: anchor))
        }
        let editor = try! AngleEditorState.initial(
            sourceIdentity: sourceIdentity, generation: generation, defaults: defaults
        )
        let frame = AngleFrameDraft(
            uncheckedId: frameId, anchor: anchor, image: nil, editor: editor, revision: 0
        )
        return .applied(state: replacing(
            frames: frames + [frame],
            activeFrameId: activeFrameId,
            retiredFrameIds: retiredFrameIds,
            retiredImageTokens: retiredImageTokens
        ))
    }

    public func adoptFrozenImage(
        expectation: AngleDraftExpectation,
        image: AngleFrozenImage
    ) -> AngleAnalysisDraftOutcome {
        if let rejection = staleRejection(expectation: expectation) { return rejection }
        guard let current = frame(frameId: expectation.frameId) else {
            return unknownFrame(expectation: expectation)
        }
        guard current.image == nil else {
            return .rejected(reason: .imageAlreadyAdopted(frameId: current.id))
        }
        guard image.anchor == current.anchor else {
            return .rejected(reason: .imageBoundToOtherFrame(
                expected: current.anchor, received: image.anchor
            ))
        }
        if let rejection = imageRejection(image: image) { return rejection }
        return .applied(state: replaceFrame(
            current,
            AngleFrameDraft(
                uncheckedId: current.id, anchor: current.anchor, image: image,
                editor: current.editor, revision: current.revision + 1
            )
        ))
    }

    /// Check order (Kotlin-documented): revision → anchor → existing
    /// image → confirmation → same-image no-op → geometry → token.
    public func replaceFrozenImage(
        expectation: AngleDraftExpectation,
        image: AngleFrozenImage,
        confirmation: AngleDiscardConfirmation
    ) -> AngleAnalysisDraftOutcome {
        if let rejection = staleRejection(expectation: expectation) { return rejection }
        guard let current = frame(frameId: expectation.frameId) else {
            return unknownFrame(expectation: expectation)
        }
        guard image.anchor == current.anchor else {
            return .rejected(reason: .imageBoundToOtherFrame(
                expected: current.anchor, received: image.anchor
            ))
        }
        guard let existing = current.image else {
            return .rejected(reason: .noImageToReplace(frameId: current.id))
        }
        guard confirmation == .confirmed else {
            return .rejected(reason: .discardConfirmationRequired(reason: .imageReplacement))
        }
        guard existing != image else { return .applied(state: self) }

        let completeAngles = current.editor.angles.count
        let draftPoints = current.editor.draft.points.count
        guard completeAngles == 0, draftPoints == 0 else {
            return .rejected(reason: .imageReplacementBlockedByGeometry(
                frameId: current.id,
                completeAngles: completeAngles,
                draftPoints: draftPoints
            ))
        }
        if let rejection = imageRejection(image: image) { return rejection }
        return .applied(state: replaceFrame(
            current,
            AngleFrameDraft(
                uncheckedId: current.id, anchor: current.anchor, image: image,
                editor: current.editor, revision: current.revision + 1
            ),
            retiredImageTokens: retiredImageTokens.union([existing.token])
        ))
    }

    public func removeFrame(
        expectation: AngleDraftExpectation,
        confirmation: AngleDiscardConfirmation
    ) -> AngleAnalysisDraftOutcome {
        if let rejection = staleRejection(expectation: expectation) { return rejection }
        guard let current = frame(frameId: expectation.frameId) else {
            return unknownFrame(expectation: expectation)
        }
        if current.hasData, confirmation != .confirmed {
            return .rejected(reason: .discardConfirmationRequired(reason: .frameRemoval))
        }
        var retiredTokens = retiredImageTokens
        if let token = current.image?.token {
            retiredTokens.insert(token)
        }
        return .applied(state: replacing(
            frames: frames.filter { $0.id != current.id },
            activeFrameId: activeFrameId == current.id ? nil : activeFrameId,
            retiredFrameIds: retiredFrameIds.union([current.id]),
            retiredImageTokens: retiredTokens
        ))
    }

    public func discardFrameDraft(
        expectation: AngleDraftExpectation,
        confirmation: AngleDiscardConfirmation
    ) -> AngleAnalysisDraftOutcome {
        if let rejection = staleRejection(expectation: expectation) { return rejection }
        guard let current = frame(frameId: expectation.frameId) else {
            return unknownFrame(expectation: expectation)
        }
        guard !current.editor.draft.points.isEmpty else { return .applied(state: self) }
        guard confirmation == .confirmed else {
            return .rejected(reason: .discardConfirmationRequired(reason: .draftWithPoints))
        }
        let editor: AngleEditorState
        switch current.editor.cancelDraft() {
        case .applied(let state): editor = state
        case .rejected(let reason):
            return .rejected(reason: .editorRejected(editorRejection: reason))
        }
        guard editor != current.editor else { return .applied(state: self) }
        return .applied(state: replaceFrame(
            current,
            AngleFrameDraft(
                uncheckedId: current.id, anchor: current.anchor, image: current.image,
                editor: editor, revision: current.revision + 1
            )
        ))
    }

    public func selectFrame(frameId: AngleFrameId?) -> AngleAnalysisDraftOutcome {
        if frameId == activeFrameId { return .applied(state: self) }
        guard let frameId else {
            return .applied(state: replacing(
                frames: frames, activeFrameId: nil,
                retiredFrameIds: retiredFrameIds, retiredImageTokens: retiredImageTokens
            ))
        }
        guard frames.contains(where: { $0.id == frameId }) else {
            return .rejected(reason: .unknownFrame(frameId: frameId))
        }
        return .applied(state: replacing(
            frames: frames, activeFrameId: frameId,
            retiredFrameIds: retiredFrameIds, retiredImageTokens: retiredImageTokens
        ))
    }

    public func moveFrame(frameId: AngleFrameId, toIndex: Int) -> AngleAnalysisDraftOutcome {
        guard let fromIndex = frames.firstIndex(where: { $0.id == frameId }) else {
            return .rejected(reason: .unknownFrame(frameId: frameId))
        }
        guard frames.indices.contains(toIndex) else {
            return .rejected(reason: .invalidFramePosition(requested: toIndex, frameCount: frames.count))
        }
        guard fromIndex != toIndex else { return .applied(state: self) }
        var reordered = frames
        let moved = reordered.remove(at: fromIndex)
        reordered.insert(moved, at: toIndex)
        return .applied(state: replacing(
            frames: reordered, activeFrameId: activeFrameId,
            retiredFrameIds: retiredFrameIds, retiredImageTokens: retiredImageTokens
        ))
    }

    public func applyEditorOutcome(
        expectation: AngleDraftExpectation,
        outcome: AngleEditorOutcome
    ) -> AngleAnalysisDraftOutcome {
        if let rejection = staleRejection(expectation: expectation) { return rejection }
        guard let current = frame(frameId: expectation.frameId) else {
            return unknownFrame(expectation: expectation)
        }
        let editor: AngleEditorState
        switch outcome {
        case .rejected(let reason):
            return .rejected(reason: .editorRejected(editorRejection: reason))
        case .applied(let state):
            editor = state
        }
        guard editor.sourceIdentity == sourceIdentity else {
            return .rejected(reason: .foreignSource(
                expectedSourceIdentity: sourceIdentity,
                receivedSourceIdentity: editor.sourceIdentity
            ))
        }
        guard editor.generation == generation else {
            return .rejected(reason: .staleGeneration(
                expectedGeneration: generation, receivedGeneration: editor.generation
            ))
        }
        if let editorAnchor = editor.anchor, editorAnchor != current.anchor {
            return .rejected(reason: .frameAnchorMismatch(
                frameId: current.id, expected: current.anchor, received: editorAnchor
            ))
        }
        if current.image == nil, editor.anchor != nil {
            return .rejected(reason: .imageNotAdopted(frameId: current.id))
        }
        // Value equality stands in for Kotlin's identity check (===):
        // identical editor content is a no-op in both readings.
        guard editor != current.editor else { return .applied(state: self) }
        return .applied(state: replaceFrame(
            current,
            AngleFrameDraft(
                uncheckedId: current.id, anchor: current.anchor, image: current.image,
                editor: editor, revision: current.revision + 1
            )
        ))
    }

    public func finalization() -> AngleAnalysisFinalization {
        guard !frames.isEmpty else { return .blocked(blockers: [.noFrames]) }
        var blockers: [AngleFinalizationBlocker] = []
        var readyFrames: [AngleFrameReady] = []
        for frame in frames {
            if let image = frame.image {
                readyFrames.append(AngleFrameReady(
                    id: frame.id, anchor: frame.anchor, image: image, angles: frame.editor.angles
                ))
            } else {
                blockers.append(.missingImage(frameId: frame.id))
            }
            let pendingPoints = frame.editor.draft.points.count
            if pendingPoints > 0 {
                blockers.append(.pendingDraft(frameId: frame.id, placedPoints: pendingPoints))
            }
            if frame.editor.angles.isEmpty {
                blockers.append(.noCompleteAngle(frameId: frame.id))
            }
        }
        guard blockers.isEmpty else { return .blocked(blockers: blockers) }
        return .ready(
            sourceIdentity: sourceIdentity,
            generation: generation,
            frames: readyFrames
        )
    }

    public static func initial(
        sourceIdentity: String,
        generation: Int64,
        defaults: AngleEditorDefaults
    ) throws -> AngleAnalysisDraftState {
        guard !sourceIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("La identidad de la fuente del análisis no puede estar vacía.")
        }
        return AngleAnalysisDraftState(
            sourceIdentity: sourceIdentity,
            generation: generation,
            frames: [],
            activeFrameId: nil,
            retiredFrameIds: [],
            retiredImageTokens: [],
            defaults: defaults
        )
    }

    // MARK: - Internals

    private func replacing(
        frames: [AngleFrameDraft],
        activeFrameId: AngleFrameId?,
        retiredFrameIds: Set<AngleFrameId>,
        retiredImageTokens: Set<String>
    ) -> AngleAnalysisDraftState {
        AngleAnalysisDraftState(
            sourceIdentity: sourceIdentity,
            generation: generation,
            frames: frames,
            activeFrameId: activeFrameId,
            retiredFrameIds: retiredFrameIds,
            retiredImageTokens: retiredImageTokens,
            defaults: defaults
        )
    }

    private func replaceFrame(
        _ previous: AngleFrameDraft,
        _ updated: AngleFrameDraft,
        retiredImageTokens: Set<String>? = nil
    ) -> AngleAnalysisDraftState {
        replacing(
            frames: frames.map { $0.id == previous.id ? updated : $0 },
            activeFrameId: activeFrameId,
            retiredFrameIds: retiredFrameIds,
            retiredImageTokens: retiredImageTokens ?? self.retiredImageTokens
        )
    }

    /// Deterministic validation: source → generation → frame → revision.
    private func staleRejection(expectation: AngleDraftExpectation) -> AngleAnalysisDraftOutcome? {
        guard expectation.sourceIdentity == sourceIdentity else {
            return .rejected(reason: .foreignSource(
                expectedSourceIdentity: sourceIdentity,
                receivedSourceIdentity: expectation.sourceIdentity
            ))
        }
        guard expectation.generation == generation else {
            return .rejected(reason: .staleGeneration(
                expectedGeneration: generation, receivedGeneration: expectation.generation
            ))
        }
        guard let current = frame(frameId: expectation.frameId) else {
            return .rejected(reason: .unknownFrame(frameId: expectation.frameId))
        }
        guard current.revision == expectation.revision else {
            return .rejected(reason: .staleFrameRevision(
                frameId: current.id,
                expectedRevision: expectation.revision,
                actualRevision: current.revision
            ))
        }
        return nil
    }

    private func unknownFrame(expectation: AngleDraftExpectation) -> AngleAnalysisDraftOutcome {
        .rejected(reason: .unknownFrame(frameId: expectation.frameId))
    }

    private func imageRejection(image: AngleFrozenImage) -> AngleAnalysisDraftOutcome? {
        if let owner = frames.first(where: { $0.image?.token == image.token }) {
            return .rejected(reason: .frozenImageAlreadyUsed(token: image.token, frameId: owner.id))
        }
        if retiredImageTokens.contains(image.token) {
            return .rejected(reason: .frozenImageRetired(token: image.token))
        }
        return nil
    }
}
