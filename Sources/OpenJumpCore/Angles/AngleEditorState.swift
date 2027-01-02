import Foundation

/// Immutable anchor triple (source identity, frame index, source PTS)
/// fixing the single frame an editor analysis belongs to.
public struct AngleFrameAnchor: Equatable, Sendable {
    public let sourceIdentity: String
    public let frameIndex: Int
    public let sourcePtsUs: Int64

    public init(sourceIdentity: String, frameIndex: Int, sourcePtsUs: Int64) throws {
        guard !sourceIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("sourceIdentity no puede estar vacía.")
        }
        guard frameIndex >= 0 else {
            throw AngleContractError("frameIndex debe ser >= 0, era \(frameIndex).")
        }
        guard sourcePtsUs >= 0 else {
            throw AngleContractError("sourcePtsUs debe ser >= 0, era \(sourcePtsUs).")
        }
        self.sourceIdentity = sourceIdentity
        self.frameIndex = frameIndex
        self.sourcePtsUs = sourcePtsUs
    }
}

/// External confirmation that a concrete frame is rendered and paused.
public struct AngleFrameConfirmation: Equatable, Sendable {
    public let frame: AngleFrameAnchor
    public let generation: Int64
    public let paused: Bool

    public init(frame: AngleFrameAnchor, generation: Int64, paused: Bool) {
        self.frame = frame
        self.generation = generation
        self.paused = paused
    }
}

/// Defaults for angles created by the editor: name is
/// `"\(namePrefix) \(ordinal)"` with a monotonic, never-reused ordinal.
public struct AngleEditorDefaults: Equatable, Sendable {
    public let namePrefix: String
    public let colorArgb: Int32
    public let colorPalette: [Int32]

    public init(namePrefix: String, colorArgb: Int32, colorPalette: [Int32] = []) throws {
        guard !namePrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("namePrefix no puede estar vacío.")
        }
        self.namePrefix = namePrefix
        self.colorArgb = colorArgb
        self.colorPalette = colorPalette
    }
}

/// One of the three marks of an angle; B is the vertex.
public enum AngleMarker: String, CaseIterable, Equatable, Sendable {
    case a = "A"
    case b = "B"
    case c = "C"

    var draftIndex: Int {
        switch self {
        case .a: return 0
        case .b: return 1
        case .c: return 2
        }
    }
}

/// Local stable identity of an angle within one editor state (not a
/// persistence id). Must be > 0.
public struct AngleId: Equatable, Hashable, Sendable {
    public let value: Int64

    public init(_ value: Int64) throws {
        guard value > 0 else {
            throw AngleContractError("AngleId debe ser > 0, era \(value).")
        }
        self.value = value
    }

    init(uncheckedValue value: Int64) {
        self.value = value
    }
}

/// A complete editor angle: three measurable marks plus presentation.
/// The initializer rejects blank names and non-measurable triples, so an
/// `Angle` never represents an incomplete or degenerate state. Name
/// length is NOT enforced here (rename/persistence apply the contract),
/// exactly like Kotlin.
public struct Angle: Equatable, Sendable {
    public let id: AngleId
    public let name: String
    public let colorArgb: Int32
    public let visible: Bool
    public let markers: AngleMarkers

    public init(id: AngleId, name: String, colorArgb: Int32, visible: Bool, markers: AngleMarkers) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("El nombre de un ángulo no puede estar vacío.")
        }
        guard case .measured = AngleGeometry.measure(markers: markers) else {
            throw AngleContractError("Un ángulo solo puede existir con una terna medible.")
        }
        self.id = id
        self.name = name
        self.colorArgb = colorArgb
        self.visible = visible
        self.markers = markers
    }

    /// Current unrounded measurement, derived from the marks.
    public var measurement: AngleMeasurement {
        AngleGeometry.measure(markers: markers)
    }

    init(uncheckedId id: AngleId, name: String, colorArgb: Int32, visible: Bool, markers: AngleMarkers) {
        self.id = id
        self.name = name
        self.colorArgb = colorArgb
        self.visible = visible
        self.markers = markers
    }

    func withMarkers(_ markers: AngleMarkers) -> Angle {
        // Caller (moveMarker) has already proven measurability.
        Angle(uncheckedId: id, name: name, colorArgb: colorArgb, visible: visible, markers: markers)
    }

    func withName(_ name: String) -> Angle {
        Angle(uncheckedId: id, name: name, colorArgb: colorArgb, visible: visible, markers: markers)
    }

    func withColorArgb(_ colorArgb: Int32) -> Angle {
        Angle(uncheckedId: id, name: name, colorArgb: colorArgb, visible: visible, markers: markers)
    }

    func withVisible(_ visible: Bool) -> Angle {
        Angle(uncheckedId: id, name: name, colorArgb: colorArgb, visible: visible, markers: markers)
    }
}

/// Partial points of the angle under construction (A → B), at most two
/// and always finite; completing the triple creates an `Angle`.
public struct AngleDraft: Equatable, Sendable {
    public let points: [AnglePoint]

    public init(points: [AnglePoint] = []) throws {
        guard points.count <= 2 else {
            throw AngleContractError("Un borrador solo puede tener 0, 1 o 2 puntos; tenía \(points.count).")
        }
        guard points.allSatisfy(\.isFinite) else {
            throw AngleContractError("Un borrador no puede contener puntos no finitos.")
        }
        self.points = points
    }

    public init(uncheckedPoints points: [AnglePoint]) {
        self.points = points
    }
}

/// Typed rejection reasons of the editor. `hiddenAngle` mirrors the
/// Kotlin `HiddenAngle` rejection type.
public enum AngleEditorRejection: Equatable, Sendable {
    case foreignSource(expectedSourceIdentity: String, receivedSourceIdentity: String)
    case staleGeneration(expectedGeneration: Int64, receivedGeneration: Int64)
    case frameNotPaused
    case otherFrame(anchor: AngleFrameAnchor, rendered: AngleFrameAnchor)
    case nonFinitePoint
    case invalidGeometry(reason: AngleInvalidReason)
    case unknownAngle(angleId: AngleId)
    case blankName
    case nameTooLong(maxCodeUnits: Int, actualCodeUnits: Int)
    case draftMarkerNotPlaced(marker: AngleMarker)
    case hiddenAngle(angleId: AngleId)
    /// Divergence from Kotlin (which throws `require` on exhausted local
    /// ids): typed rejection instead.
    case angleIdSpaceExhausted
}

/// Result of an editor action: new immutable state or typed rejection
/// with the previous state untouched.
public enum AngleEditorOutcome: Equatable, Sendable {
    case applied(state: AngleEditorState)
    case rejected(reason: AngleEditorRejection)
}

/// Pure editor state for manual 2D angles on ONE anchored frame.
/// Faithful port of the Android `AngleEditorState`: the first placed
/// point fixes the immutable anchor; geometry edits require a current
/// paused confirmation of that frame; presentation actions (rename,
/// color, visibility, selection, delete) do not. A hidden angle can
/// never stay selected. Every operation returns an `AngleEditorOutcome`.
public struct AngleEditorState: Equatable, Sendable {
    public let sourceIdentity: String
    public let generation: Int64
    public let anchor: AngleFrameAnchor?
    public let angles: [Angle]
    public let draft: AngleDraft
    public let selectedAngleId: AngleId?
    public let externallyPersistedAngleIds: Set<AngleId>

    private let nextAngleId: Int64
    private let nextAngleOrdinal: Int
    private let defaults: AngleEditorDefaults

    init(
        sourceIdentity: String,
        generation: Int64,
        anchor: AngleFrameAnchor?,
        angles: [Angle],
        draft: AngleDraft,
        selectedAngleId: AngleId?,
        externallyPersistedAngleIds: Set<AngleId>,
        nextAngleId: Int64,
        nextAngleOrdinal: Int,
        defaults: AngleEditorDefaults
    ) {
        self.sourceIdentity = sourceIdentity
        self.generation = generation
        self.anchor = anchor
        self.angles = angles
        self.draft = draft
        self.selectedAngleId = selectedAngleId
        self.externallyPersistedAngleIds = externallyPersistedAngleIds
        self.nextAngleId = nextAngleId
        self.nextAngleOrdinal = nextAngleOrdinal
        self.defaults = defaults
    }

    /// Whether this editor's geometry should be drawn over `frame`
    /// (exactly the anchor; navigation never mutates state).
    public func showsGeometryAt(frame: AngleFrameAnchor) -> Bool {
        anchor == frame
    }

    public func placePoint(
        point: AnglePoint,
        confirmation: AngleFrameConfirmation,
        selectOnComplete: Bool = true
    ) -> AngleEditorOutcome {
        if let rejection = rejectionFor(confirmation: confirmation) {
            return .rejected(reason: rejection)
        }
        guard point.isFinite else { return .rejected(reason: .nonFinitePoint) }

        let anchored = anchor ?? confirmation.frame
        let points = draft.points + [point]
        guard points.count >= 3 else {
            return .applied(state: replacing(
                anchor: anchored,
                angles: angles,
                draft: AngleDraft(uncheckedPoints: points),
                selectedAngleId: selectedAngleId,
                externallyPersistedAngleIds: externallyPersistedAngleIds,
                nextAngleId: nextAngleId,
                nextAngleOrdinal: nextAngleOrdinal
            ))
        }

        let markers = AngleMarkers(a: points[0], b: points[1], c: points[2])
        switch AngleGeometry.measure(markers: markers) {
        case .invalid(let reason):
            return .rejected(reason: .invalidGeometry(reason: reason))
        case .measured:
            guard nextAngleId < Int64.max else {
                return .rejected(reason: .angleIdSpaceExhausted)
            }
            let resolvedColor: Int32
            if defaults.colorPalette.isEmpty {
                resolvedColor = defaults.colorArgb
            } else {
                let count = defaults.colorPalette.count
                let index = ((nextAngleOrdinal - 1) % count + count) % count
                resolvedColor = defaults.colorPalette[index]
            }
            let angleId = AngleId(uncheckedValue: nextAngleId)
            let angle = Angle(uncheckedId: angleId,
                name: "\(defaults.namePrefix) \(nextAngleOrdinal)",
                colorArgb: resolvedColor,
                visible: true,
                markers: markers
            )
            return .applied(state: replacing(
                anchor: anchored,
                angles: angles + [angle],
                draft: AngleDraft(uncheckedPoints: []),
                selectedAngleId: selectOnComplete ? angle.id : selectedAngleId,
                externallyPersistedAngleIds: externallyPersistedAngleIds,
                nextAngleId: nextAngleId + 1,
                nextAngleOrdinal: saturatedIncrement(nextAngleOrdinal)
            ))
        }
    }

    public func moveMarker(
        angleId: AngleId,
        marker: AngleMarker,
        point: AnglePoint,
        confirmation: AngleFrameConfirmation
    ) -> AngleEditorOutcome {
        if let rejection = rejectionFor(confirmation: confirmation) {
            return .rejected(reason: rejection)
        }
        guard let index = angles.firstIndex(where: { $0.id == angleId }) else {
            return .rejected(reason: .unknownAngle(angleId: angleId))
        }
        guard point.isFinite else { return .rejected(reason: .nonFinitePoint) }

        let angle = angles[index]
        let markers = angle.markers.replacing(marker: marker, point: point)
        switch AngleGeometry.measure(markers: markers) {
        case .invalid(let reason):
            return .rejected(reason: .invalidGeometry(reason: reason))
        case .measured:
            var updated = angles
            updated[index] = angle.withMarkers(markers)
            return .applied(state: replacing(anchor: anchor, angles: updated, draft: draft,
                selectedAngleId: selectedAngleId,
                externallyPersistedAngleIds: externallyPersistedAngleIds,
                nextAngleId: nextAngleId,
                nextAngleOrdinal: nextAngleOrdinal
            ))
        }
    }

    public func moveDraftMarker(
        marker: AngleMarker,
        point: AnglePoint,
        confirmation: AngleFrameConfirmation
    ) -> AngleEditorOutcome {
        if let rejection = rejectionFor(confirmation: confirmation) {
            return .rejected(reason: rejection)
        }
        let index = marker.draftIndex
        guard index < draft.points.count else {
            return .rejected(reason: .draftMarkerNotPlaced(marker: marker))
        }
        guard point.isFinite else { return .rejected(reason: .nonFinitePoint) }

        var points = draft.points
        points[index] = point
        return .applied(state: replacing(anchor: anchor, angles: angles, 
            draft: AngleDraft(uncheckedPoints: points),
            selectedAngleId: selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    public func cancelDraft() -> AngleEditorOutcome {
        guard !draft.points.isEmpty else { return .applied(state: self) }
        return .applied(state: replacing(anchor: anchor, angles: angles, 
            draft: AngleDraft(uncheckedPoints: []),
            selectedAngleId: selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    public func undoDraftPoint() -> AngleEditorOutcome {
        guard !draft.points.isEmpty else { return .applied(state: self) }
        return .applied(state: replacing(anchor: anchor, angles: angles, 
            draft: AngleDraft(uncheckedPoints: Array(draft.points.dropLast())),
            selectedAngleId: selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    public func rename(angleId: AngleId, name: String) -> AngleEditorOutcome {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .rejected(reason: .blankName)
        }
        guard AngleMarkNameContract.fits(name) else {
            return .rejected(reason: .nameTooLong(
                maxCodeUnits: AngleMarkNameContract.maxCodeUnits,
                actualCodeUnits: AngleMarkNameContract.codeUnits(name)
            ))
        }
        return updateAngle(angleId: angleId) { $0.withName(name) }
    }

    public func setColor(angleId: AngleId, colorArgb: Int32) -> AngleEditorOutcome {
        updateAngle(angleId: angleId) { $0.withColorArgb(colorArgb) }
    }

    public func setVisible(angleId: AngleId, visible: Bool) -> AngleEditorOutcome {
        guard let index = angles.firstIndex(where: { $0.id == angleId }) else {
            return .rejected(reason: .unknownAngle(angleId: angleId))
        }
        var updated = angles
        updated[index] = updated[index].withVisible(visible)
        return .applied(state: replacing(anchor: anchor, angles: updated, draft: draft,
            selectedAngleId: (!visible && selectedAngleId == angleId) ? nil : selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    public func select(angleId: AngleId?) -> AngleEditorOutcome {
        guard let angleId else {
            return .applied(state: replacing(anchor: anchor, angles: angles, draft: draft, 
                selectedAngleId: nil,
                externallyPersistedAngleIds: externallyPersistedAngleIds,
                nextAngleId: nextAngleId,
                nextAngleOrdinal: nextAngleOrdinal
            ))
        }
        guard let angle = angles.first(where: { $0.id == angleId }) else {
            return .rejected(reason: .unknownAngle(angleId: angleId))
        }
        guard angle.visible else {
            return .rejected(reason: .hiddenAngle(angleId: angleId))
        }
        return .applied(state: replacing(anchor: anchor, angles: angles, draft: draft, 
            selectedAngleId: angleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    public func markExternallyPersisted(angleId: AngleId) -> AngleEditorOutcome {
        guard angles.contains(where: { $0.id == angleId }) else {
            return .rejected(reason: .unknownAngle(angleId: angleId))
        }
        guard !externallyPersistedAngleIds.contains(angleId) else {
            return .applied(state: self)
        }
        return .applied(state: replacing(anchor: anchor, angles: angles, draft: draft, 
            selectedAngleId: selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds.union([angleId]),
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    public func deleteAngle(angleId: AngleId) -> AngleEditorOutcome {
        guard angles.contains(where: { $0.id == angleId }) else {
            return .rejected(reason: .unknownAngle(angleId: angleId))
        }
        return .applied(state: replacing(anchor: anchor, angles: angles.filter { $0.id != angleId }, draft: draft,
            selectedAngleId: selectedAngleId == angleId ? nil : selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds.subtracting([angleId]),
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    // MARK: - Factories

    public static func initial(
        sourceIdentity: String,
        generation: Int64,
        defaults: AngleEditorDefaults
    ) throws -> AngleEditorState {
        guard !sourceIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("La identidad de la fuente del editor de ángulos no puede estar vacía.")
        }
        return AngleEditorState(
            sourceIdentity: sourceIdentity,
            generation: generation,
            anchor: nil,
            angles: [],
            draft: try AngleDraft(points: []),
            selectedAngleId: nil,
            externallyPersistedAngleIds: [],
            nextAngleId: 1,
            nextAngleOrdinal: 1,
            defaults: defaults
        )
    }

    public static func rehydrate(
        sourceIdentity: String,
        generation: Int64,
        anchor: AngleFrameAnchor?,
        angles: [Angle],
        defaults: AngleEditorDefaults,
        draft: AngleDraft = AngleDraft(uncheckedPoints: []),
        selectedAngleId: AngleId? = nil,
        externallyPersistedAngleIds: Set<AngleId> = []
    ) throws -> AngleEditorState {
        guard !sourceIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AngleContractError("La identidad de la fuente del editor de ángulos no puede estar vacía.")
        }
        if let anchor {
            guard anchor.sourceIdentity == sourceIdentity else {
                throw AngleContractError("El ancla rehidratada es de \(anchor.sourceIdentity), no de \(sourceIdentity).")
            }
        } else {
            guard angles.isEmpty else {
                throw AngleContractError("No se pueden rehidratar ángulos sin ancla: su geometría pertenece a un frame.")
            }
            guard draft.points.isEmpty else {
                throw AngleContractError("No se puede rehidratar un borrador sin ancla.")
            }
        }

        let ids = angles.map(\.id)
        guard Set(ids).count == ids.count else {
            throw AngleContractError("Los ids locales rehidratados deben ser únicos; llegaron \(ids.map(\.value)).")
        }
        let maxId = ids.map(\.value).max()
        if let maxId {
            guard maxId < Int64.max else {
                throw AngleContractError("No quedan ids locales disponibles: el id máximo rehidratado es \(maxId).")
            }
        }
        let nextId = (maxId.map { $0 + 1 }) ?? 1

        var selected: AngleId? = nil
        if let selectedAngleId {
            guard let angle = angles.first(where: { $0.id == selectedAngleId }) else {
                throw AngleContractError("El ángulo seleccionado rehidratado (\(selectedAngleId.value)) no existe en la lista.")
            }
            selected = angle.visible ? selectedAngleId : nil
        }
        let unknownPersisted = externallyPersistedAngleIds.subtracting(Set(ids))
        guard unknownPersisted.isEmpty else {
            throw AngleContractError("Se marcaron como persistidos ids que no están en la lista: \(unknownPersisted.map(\.value).sorted()).")
        }

        var ordinal = 1
        while angles.contains(where: { $0.name == "\(defaults.namePrefix) \(ordinal)" }) {
            guard ordinal < Int.max else {
                throw AngleContractError("No quedan ordinales de nombre disponibles para el prefijo '\(defaults.namePrefix)'.")
            }
            ordinal += 1
        }

        return AngleEditorState(
            sourceIdentity: sourceIdentity,
            generation: generation,
            anchor: anchor,
            angles: angles,
            draft: draft,
            selectedAngleId: selected,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextId,
            nextAngleOrdinal: ordinal,
            defaults: defaults
        )
    }

    // MARK: - Internals

    private func updateAngle(
        angleId: AngleId,
        transform: (Angle) -> Angle
    ) -> AngleEditorOutcome {
        guard let index = angles.firstIndex(where: { $0.id == angleId }) else {
            return .rejected(reason: .unknownAngle(angleId: angleId))
        }
        var updated = angles
        updated[index] = transform(updated[index])
        return .applied(state: replacing(anchor: anchor, angles: updated, draft: draft,
            selectedAngleId: selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal
        ))
    }

    /// Deterministic confirmation order: source → generation → pause → anchor.
    private func rejectionFor(confirmation: AngleFrameConfirmation) -> AngleEditorRejection? {
        let frame = confirmation.frame
        if frame.sourceIdentity != sourceIdentity {
            return .foreignSource(
                expectedSourceIdentity: sourceIdentity,
                receivedSourceIdentity: frame.sourceIdentity
            )
        }
        if confirmation.generation != generation {
            return .staleGeneration(
                expectedGeneration: generation,
                receivedGeneration: confirmation.generation
            )
        }
        guard confirmation.paused else { return .frameNotPaused }
        if let currentAnchor = anchor, frame != currentAnchor {
            return .otherFrame(anchor: currentAnchor, rendered: frame)
        }
        return nil
    }

    private func replacing(
        anchor: AngleFrameAnchor?,
        angles: [Angle],
        draft: AngleDraft,
        selectedAngleId: AngleId?,
        externallyPersistedAngleIds: Set<AngleId>,
        nextAngleId: Int64,
        nextAngleOrdinal: Int
    ) -> AngleEditorState {
        AngleEditorState(
            sourceIdentity: sourceIdentity,
            generation: generation,
            anchor: anchor,
            angles: angles,
            draft: draft,
            selectedAngleId: selectedAngleId,
            externallyPersistedAngleIds: externallyPersistedAngleIds,
            nextAngleId: nextAngleId,
            nextAngleOrdinal: nextAngleOrdinal,
            defaults: defaults
        )
    }

    private func saturatedIncrement(_ value: Int) -> Int {
        value == Int.max ? Int.max : value + 1
    }
}

private extension AngleMarkers {
    func replacing(marker: AngleMarker, point: AnglePoint) -> AngleMarkers {
        switch marker {
        case .a: return AngleMarkers(a: point, b: b, c: c)
        case .b: return AngleMarkers(a: a, b: point, c: c)
        case .c: return AngleMarkers(a: a, b: b, c: point)
        }
    }
}
