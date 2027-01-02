#if os(iOS)
import AVFoundation
import Combine
import CoreMedia
import Foundation
import UIKit
import OpenJumpCore

// MARK: - Owned paths (unique per recording, backup-excluded)

enum JumpVideoCapturePaths {
    /// Creates unique temporaryDirectory/OpenJumpCapture/<UUID>/capture.mov,
    /// excluded from backup where applicable. Caller owns the directory.
    static func makeOwnedCaptureDirectory(
        fileManager: FileManager = .default
    ) throws -> (directory: URL, fileURL: URL) {
        let temporary = fileManager.temporaryDirectory
        let root = temporary.appendingPathComponent(JumpVideoCaptureLimits.stagingRootName, isDirectory: true)
        let owned = root.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try fileManager.createDirectory(at: owned, withIntermediateDirectories: true)
        try setExcludedFromBackup(at: root)
        try setExcludedFromBackup(at: owned)
        let fileURL = owned.appendingPathComponent(JumpVideoCaptureLimits.captureFileName)
        return (owned, fileURL)
    }

    static func setExcludedFromBackup(at url: URL) throws {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutable.setResourceValues(values)
    }

    /// True only for our own generated layout (…/OpenJumpCapture/<uuid>/capture.mov).
    static func isOwnedCaptureURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        guard url.lastPathComponent == JumpVideoCaptureLimits.captureFileName else { return false }
        let parent = url.deletingLastPathComponent()
        guard UUID(uuidString: parent.lastPathComponent) != nil else { return false }
        return parent.deletingLastPathComponent().lastPathComponent == JumpVideoCaptureLimits.stagingRootName
    }

    /// Exact pair guard used by the lease sweep/borrow barrier: the directory
    /// must be the canonical parent of the file AND the file must live under
    /// our own temporaryDirectory/OpenJumpCapture/<UUID>/capture.mov. Rejects
    /// mismatched pairs and foreign roots without crashing or deleting
    /// anything foreign (lexical canonicalization via standardizedFileURL
    /// plus temporary-root prefix plus exact depth plus owned-factory
    /// provenance; symlinks are not resolved). Used by the engine-owned lease.
    static func isValidOwnedPair(directory: URL, fileURL: URL, fileManager: FileManager = .default) -> Bool {
        guard isOwnedCaptureURL(fileURL) else { return false }
        let canonicalDir = directory.standardizedFileURL
        let canonicalParent = fileURL.deletingLastPathComponent().standardizedFileURL
        guard canonicalDir == canonicalParent else { return false }
        let expectedRoot = fileManager.temporaryDirectory
            .appendingPathComponent(JumpVideoCaptureLimits.stagingRootName, isDirectory: true)
            .standardizedFileURL
        guard canonicalDir.path.hasPrefix(expectedRoot.path + "/") else { return false }
        return canonicalDir.deletingLastPathComponent().standardizedFileURL == expectedRoot
    }
}

// MARK: - Owned recording lease + borrower barrier

// Non-negotiable handoff obligations (enforced by this lease, rechecked in C2):
// - The raw capture file is an explicit OWNER lease, finalized separately
//   from any UI result. source is always .camera, never .files.
// - markDiscard/dispose are idempotent. Physical removal deletes ONLY this
//   lease's own generated UUID directory, and ONLY after the writer finalized
//   (delegate fired) AND every acquired borrower released. Unique directory
//   per recording; never sweep old roots.
// - Borrower holds its owner strongly. The file URL is borrowed only after
//   finalization/success; never hand out a raw unowned URL as the sole
//   public handoff.
// - A preview consumer MUST tear down its player/item/observers BEFORE
//   releasing its borrower. A future importer MUST retain the borrower INSIDE
//   the worker until real worker-exit/ownership-transfer, NOT merely until a
//   cancellation continuation resumes or a deadline fires. No importer
//   changes exist in C1.

final class JumpVideoCaptureLease: @unchecked Sendable {
    /// Provenance of every captured file. Never .files/.photos for capture.
    static let captureSource: JumpVideoSource = .camera

    let fileURL: URL
    let source: JumpVideoSource = .camera

    private let ownedDirectory: URL
    private let lock = NSLock()
    private var writerFinalized = false
    private var borrowerCount = 0
    private var disposed = false

    init(ownedDirectory: URL, fileURL: URL) {
        self.ownedDirectory = ownedDirectory
        self.fileURL = fileURL
    }

    var isWriterFinalized: Bool {
        lock.lock()
        defer { lock.unlock() }
        return writerFinalized
    }

    /// Called exactly once by the engine when didFinishRecordingTo fires for
    /// this lease's own URL. Idempotent.
    func markWriterFinalized() {
        lock.lock()
        writerFinalized = true
        let shouldSweep = disposed && borrowerCount == 0
        lock.unlock()
        if shouldSweep { sweepOwnedDirectory() }
    }

    /// User discard intent (Cancel / Re-record). Idempotent; physical removal
    /// still waits for writer-finalized + all borrowers released.
    func markDiscard() {
        lock.lock()
        disposed = true
        let shouldSweep = writerFinalized && borrowerCount == 0
        lock.unlock()
        if shouldSweep { sweepOwnedDirectory() }
    }

    /// Explicit teardown. Idempotent; same gated removal as markDiscard.
    func dispose() {
        lock.lock()
        disposed = true
        let shouldSweep = writerFinalized && borrowerCount == 0
        lock.unlock()
        if shouldSweep { sweepOwnedDirectory() }
    }

    /// Borrow the finalized file. Returns nil until the writer finalized or
    /// after discard/dispose (fail-closed), and nil for any mismatched
    /// directory pair (never vends foreign layouts). The borrower retains this
    /// owner, so the file cannot vanish while borrowed. Used by the engine
    /// discard probe and the future import worker (retain INSIDE worker until
    /// real exit/transfer).
    func acquireBorrower() -> JumpVideoCaptureBorrower? {
        // Mismatched pair fails closed (never vends, never crashes).
        guard JumpVideoCapturePaths.isValidOwnedPair(directory: ownedDirectory, fileURL: fileURL) else { return nil }
        lock.lock()
        guard writerFinalized, !disposed else {
            lock.unlock()
            return nil
        }
        borrowerCount += 1
        lock.unlock()
        return JumpVideoCaptureBorrower(owner: self)
    }

    fileprivate func releaseBorrower() {
        lock.lock()
        if borrowerCount > 0 { borrowerCount -= 1 }
        let shouldSweep = disposed && writerFinalized && borrowerCount == 0
        lock.unlock()
        if shouldSweep { sweepOwnedDirectory() }
    }

    private func sweepOwnedDirectory() {
        // ONLY our own generated UUID directory under our own temp root with
        // exact directory==fileURL-parent. Never a foreign path, never a
        // mismatched pair. Fail-closed without crashing; the engine only ever
        // passes factory pairs.
        guard JumpVideoCapturePaths.isValidOwnedPair(directory: ownedDirectory, fileURL: fileURL) else { return }
        try? FileManager.default.removeItem(at: ownedDirectory)
    }

    deinit { dispose() }
}

/// Scoped read of a finalized lease. Holds the owner strongly; release (or
/// deinit) is idempotent. Preview/import workers must keep this object alive
/// until they fully exited and tore down their player/item/observers.
final class JumpVideoCaptureBorrower: @unchecked Sendable {
    private let lock = NSLock()
    private var owner: JumpVideoCaptureLease?
    /// Valid only while borrowed (owner retained). Never use after release.
    /// Takes the lock before reading the mutable owner (the fileURL itself is
    /// immutable, but owner is mutated under lock on release). Used by the
    /// engine stale probe and future workers.
    var fileURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return owner?.fileURL
    }

    init(owner: JumpVideoCaptureLease) {
        self.owner = owner
    }

    func release() {
        lock.lock()
        let owner = self.owner
        self.owner = nil
        lock.unlock()
        owner?.releaseBorrower()
    }

    deinit { release() }
}

// MARK: - Synchronous UI event gate + immutable take (used by engine AND tests)

/// Originating request ticket captured BEFORE the session-queue hop on the
/// actual facade/engine public entry and propagated unchanged through
/// config/start/phase/event publication. Old queued work keeps its OLD
/// generation even after a synchronous MainActor invalidate, so it can never
/// borrow the NEW generation at publish time. Snapshots only; never held
/// across blocking AVFoundation calls. Sendable value type.
struct JumpVideoCaptureRequestTicket: Equatable, Sendable {
    /// Generation frozen at call time. Compared against the live gate under lock.
    let generation: UInt64
}

/// Bounded shared ticket that lets MainActor synchronously invalidate queued
/// engine events even before the serial queue processes cancel/dispose/
/// viewDisappeared/background. The engine stamps every Event with the current
/// generation under lock; the facade accepts only events whose generation
/// still matches at delivery. Merely comparing epoch>=lastApplied is
/// insufficient because cancel is async and a stale event may arrive first.
/// Uses a locked generation (not unrestricted main-reading of serial-queue
/// properties); no weak-self check substitutes for generation. Used by the
/// engine publish path AND the facade onEvent gate.
final class JumpVideoCaptureEventGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var disposed = false
    /// Live foreground/visible authority owned by this locked gate (never a
    /// stale captured isActive bool). Two independent flags: appForeground
    /// (true OS foreground; a permission-alert temporary inactive never
    /// touches this) and viewVisible (explicit view appeared/disappeared).
    /// Combined eligibility is BOTH && not disposed. Set synchronously from
    /// MainActor lifecycle entries and synchronously at true-background
    /// delivery BEFORE the queue hop.
    private var appForeground = true
    /// View-visible flag. Defaults true ONLY so directly-instantiated unit
    /// gates keep legacy isForegroundActive semantics; the facade init sets
    /// the ACTUAL gate hidden (allocated != visible) before any capture event.
    private var viewVisible = true
    func currentGeneration() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }
    func isDisposed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return disposed
    }
    @discardableResult
    func invalidate() -> UInt64 {
        lock.lock()
        generation &+= 1
        let next = generation
        lock.unlock()
        return next
    }
    func markDisposed() {
        lock.lock()
        disposed = true
        generation &+= 1
        lock.unlock()
    }
    /// Freezes the originating ticket for THIS operation. Call synchronously
    /// at public-entry time, BEFORE sessionQueue.async. Never inside the
    /// queued block (that would read the post-invalidate generation).
    func issueTicket() -> JumpVideoCaptureRequestTicket {
        lock.lock()
        defer { lock.unlock() }
        return JumpVideoCaptureRequestTicket(generation: generation)
    }
    /// True only while this EXACT ticket is still current and not disposed.
    /// Old tickets stay stale after any invalidate; explicit new requests
    /// issue fresh live tickets. Snapshot only; never held across blocking calls.
    func isTicketLive(_ ticket: JumpVideoCaptureRequestTicket) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !disposed && ticket.generation == generation
    }
    /// Sets the APP-foreground flag ONLY (never view visibility). True
    /// background delivery sets false + invalidate synchronously; the
    /// explicit OS foreground notification restores true (never starts
    /// anything by itself). A permission-alert temporary inactive never
    /// calls this.
    func setForegroundActive(_ active: Bool) {
        lock.lock()
        appForeground = active
        lock.unlock()
    }
    /// Sets the VIEW-visible flag ONLY (never app foreground). Facade
    /// viewAppeared sets true; viewDisappeared/dispose set false. Appearance
    /// can never resurrect a true-background appForeground.
    func setViewVisible(_ visible: Bool) {
        lock.lock()
        viewVisible = visible
        lock.unlock()
    }
    /// Queue-safe locked snapshot of app foreground alone.
    func isAppForeground() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return appForeground
    }
    /// Queue-safe locked snapshot of view visibility alone.
    func isViewVisible() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return viewVisible
    }
    /// Combined eligibility as existing callers expect: true app foreground
    /// AND view visible AND not disposed. Every prepare/start/didStart/
    /// finish/UI-delivery aggregate gate consults this, so appearance while
    /// backgrounded (or foreground while view-hidden) stays ineligible.
    func isForegroundActive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !disposed && appForeground && viewVisible
    }
    /// Atomic pre-start decision for ONE originating ticket: ticket still
    /// live AND both app-foreground and view-visible AND not disposed, under
    /// ONE lock (never held across blocking AVFoundation calls). Consumed by
    /// the prepareOnQueue post-configure pre-start guard and by the
    /// viewAppeared restart pre/post guards.
    func canBeginNativeStart(ticket: JumpVideoCaptureRequestTicket) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !disposed && ticket.generation == generation && appForeground && viewVisible
    }
    func accepts(eventGeneration: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !disposed && eventGeneration == generation
    }
}

/// Immutable snapshot taken at startRecording: the generation and owned URL
/// for THIS take. The delegate uses the ACTUAL policy (never a tautological
/// current==current) to decide UI acceptance; OWN lease finalization still
/// runs even when UI is rejected, and foreign URLs never finalize/publish/
/// delete the current context. Stored by the engine as pendingTake; tested
/// directly by unit tests.
struct JumpVideoCaptureTakeContext {
    let epoch: UInt64
    let fileURL: URL
    /// Originating request-ticket generation for THIS take, frozen at the
    /// startRecording entry before the queue hop (never relabelled with the
    /// current generation at publish). Declared WITHOUT a default initializer
    /// because a stored `let` with a declaration default is OMITTED from the
    /// synthesized memberwise initializer (Swift SE-0242: only variables get
    /// synthesized defaults, not constants); the explicit init below keeps
    /// BOTH legacy 2-arg construction (defaults to 0) and the engine 3-arg
    /// call compiling with identical semantics. Old acceptsUI semantics are
    /// unchanged.
    let ticketGeneration: UInt64
    /// Explicit initializer preserving legacy 2-arg construction (default 0)
    /// and the actual engine 3-arg call. Assigns ALL stored lets.
    init(epoch: UInt64, fileURL: URL, ticketGeneration: UInt64 = 0) {
        self.epoch = epoch
        self.fileURL = fileURL
        self.ticketGeneration = ticketGeneration
    }
    func acceptsUI(currentEpoch: UInt64, currentURL: URL?) -> Bool {
        JumpVideoCapturePolicy.acceptsUICallback(
            capturedEpoch: epoch,
            currentEpoch: currentEpoch,
            capturedURL: fileURL,
            currentURL: currentURL)
    }
    /// Ticket acceptance for delegate/UI purposes: the take's originating
    /// generation must still equal the live gate. Consumed by the engine
    /// didStart/finish paths alongside acceptsUI + suspension + disposal.
    func acceptsTicket(currentGeneration: UInt64) -> Bool {
        ticketGeneration == currentGeneration
    }
    /// Reconstructs the originating request ticket for THIS take from the
    /// stored generation (never the live gate's current generation), so the
    /// didStart/finish take-progress publishes cannot borrow a post-invalidate
    /// generation at publish time. No new stored state; pure value mapping.
    var originatingTicket: JumpVideoCaptureRequestTicket {
        JumpVideoCaptureRequestTicket(generation: ticketGeneration)
    }
}

// MARK: - Runtime capabilities (reported, never asserted as clocks)

// MARK: - Authoritative take intent (consumed by the engine, tested directly)

/// Small pure take-intent/transition context. This is the SINGLE authority
/// for starting/recording/finalizing/finished take transitions and for
/// stop/suspend/dispose termination intents; the engine executes the returned
/// effects on its serial queue (retaining URL + lease independently) and
/// issues AVCapture verbs exactly as directed. No output.stop is issued from
/// observers bypassing this context.
///
/// Merge is monotonic (dispose > suspend > plain stop): a later cancel can
/// never downgrade an already-parked suspend/dispose. Transient termination
/// is consumed ONLY by the matching native finish (exactly once), never by
/// cancel. Duplicate native starts have no effect; finish without start
/// still emits the deferred termination effect exactly once; a second finish
/// emits none. Wrong-URL callbacks are rejected by the engine BEFORE
/// touching this context, and clean up their OWN context only. A stalled
/// delegate retains ownership; finalization is never manufactured.
struct JumpVideoCaptureTakeIntent: Equatable, Sendable {
    /// Live take mode. `finished` is terminal for this take.
    enum Mode: Equatable, Sendable {
        case starting
        case recording
        case finalizing
        case finished
    }
    /// Termination intent, monotonically merged. None < stop < suspend < dispose.
    enum Termination: Equatable, Sendable {
        case none
        case stop
        case suspend
        case dispose
    }
    /// Effect for the engine to execute when native start fires.
    enum StartedEffect: Equatable, Sendable {
        /// No parked intent and UI live: mark actual recording.
        case markRecording
        /// Intent parked or UI not live: finalizing + stop exactly once.
        case stopOnce
        /// Duplicate/late start (not starting): no effect.
        case ignore
    }
    /// Deferred effect for the engine to execute AFTER the matching native
    /// finish (never before). Emitted exactly once per take.
    enum FinishedEffect: Equatable, Sendable {
        case none
        case stopSession
        case fullTeardown
    }

    private(set) var mode: Mode
    private(set) var termination: Termination
    private var finishConsumed: Bool

    init(mode: Mode = .starting) {
        self.mode = mode
        self.termination = .none
        self.finishConsumed = false
    }

    /// Resets the authoritative intent for a NEW owned take. Called by the
    /// engine in startRecording AFTER readiness/disposed/output guards and
    /// owned dir/lease success, BEFORE storing pendingTake/.starting/
    /// nativeStart. Clears mode to starting, termination to none, and the
    /// finish-consumed latch (a prior take left finished/consumed, which
    /// would ignore the next native start/finish and drop deferred
    /// suspend/dispose). Never called in didStart/finish/background/stop/
    /// cancel (that would lose parked intents).
    mutating func resetForNewTake() {
        mode = .starting
        termination = .none
        finishConsumed = false
    }

    private static func rank(_ intent: Termination) -> Int {
        switch intent {
        case .none: return 0
        case .stop: return 1
        case .suspend: return 2
        case .dispose: return 3
        }
    }

    /// Merges a termination request monotonically. Dispose is terminal;
    /// suspend beats plain stop; nothing ever downgrades.
    mutating func request(_ intent: Termination) {
        guard Self.rank(intent) > Self.rank(termination) else { return }
        termination = intent
    }

    /// User stop arriving while recording: moves to finalizing now (the
    /// engine then issues the single native stop). Returns false unless the
    /// take is currently recording (no duplicate stop from finalizing).
    mutating func stopFromRecording() -> Bool {
        guard mode == .recording else { return false }
        mode = .finalizing
        request(.stop)
        return true
    }

    /// Native start for the matching take. Produces `.stopOnce` when any
    /// termination was already parked (or the take cannot show UI), else
    /// marks recording. Duplicate starts (mode != starting) are ignored.
    /// `uiLive` folds hidden/suspended/disposed/superseded-take: a start
    /// that cannot show UI must still stop exactly once (never reopen UI).
    mutating func nativeStarted(uiLive: Bool) -> StartedEffect {
        guard mode == .starting else { return .ignore }
        if termination != .none || !uiLive {
            if !uiLive && termination == .none {
                // Hidden start still parks a suspend so the session stops
                // after finish (fail closed while hidden).
                termination = .suspend
            }
            mode = .finalizing
            return .stopOnce
        }
        mode = .recording
        return .markRecording
    }

    /// Matching native finish (right URL already verified by the engine;
    /// also covers finish-without-start since start failure surfaces as a
    /// finish error). Consumes transient termination exactly once and reports
    /// the deferred post-finish effect. Never tears down before finish.
    mutating func nativeFinished() -> FinishedEffect {
        guard !finishConsumed else { return .none }
        finishConsumed = true
        mode = .finished
        switch termination {
        case .none, .stop:
            return .none
        case .suspend:
            return .stopSession
        case .dispose:
            return .fullTeardown
        }
    }
}

/// Actual discovered capture facts. Dimensions and finite FPS ranges are
/// capabilities only; frame durations are left at the runtime safe default
/// in this slice. No nominal-FPS clock, no 120/240 promise, no model caps.
struct JumpVideoCaptureCapabilities: Equatable {
    struct FrameRateRange: Equatable {
        let minFPS: Double
        let maxFPS: Double
    }
    let width: Int
    let height: Int
    let frameRateRanges: [FrameRateRange]
    let codec: String
    let isFrontCamera: Bool
}

#endif
