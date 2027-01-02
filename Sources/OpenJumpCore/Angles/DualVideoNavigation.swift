/// Indexed stills and continuous playback share the same source-time anchors.
/// Arrays come from validated, ordered manifests and are replaced only on import.
public struct DualVideoNavigation: Sendable {
    public enum Slot: Hashable, Sendable { case a, b }
    public enum Mode: Hashable, Sendable { case locked, adjustA, adjustB }
    public enum Limit: Sendable { case before, inside, after }

    public struct SecondaryPosition: Sendable {
        public let timeUs: Int64
        public let delayUs: Int64
        public let limit: Limit
    }

    private var timesA: [Int64] = []
    private var timesB: [Int64] = []
    public private(set) var indexA = 0
    public private(set) var indexB = 0
    public private(set) var syncIndexA = 0
    public private(set) var syncIndexB = 0
    public private(set) var mode: Mode = .locked
    public private(set) var masterSlot: Slot = .a

    public private(set) var phaseEndIndexA: Int?
    public private(set) var phaseEndIndexB: Int?
    public var phaseNormalized = false

    public private(set) var startMark: Int?
    public private(set) var endMark: Int?
    public private(set) var commonOnly = false
    public var repeating = false

    public init() {}

    /// Signed offset between event positions within each recording, ignoring container origins.
    public var offsetUs: Int64 {
        guard let a = timesA.first, let b = timesB.first else { return 0 }
        let elapsedA = timesA[mode == .locked ? syncIndexA : indexA] - a
        let elapsedB = timesB[mode == .locked ? syncIndexB : indexB] - b
        return elapsedB - elapsedA
    }

    public mutating func returnToSync() {
        mode = .locked
        seek(activeSync)
    }

    // MARK: - Master / follower helpers

    public var effectiveMasterSlot: Slot { controlsB ? .b : .a }
    private var masterTimes: [Int64] { controlsB ? timesB : timesA }
    private var followerTimes: [Int64] { controlsB ? timesA : timesB }
    private var masterIndex: Int { controlsB ? indexB : indexA }
    private var followerIndex: Int { controlsB ? indexA : indexB }
    private var masterSync: Int { controlsB ? syncIndexB : syncIndexA }
    private var followerSync: Int { controlsB ? syncIndexA : syncIndexB }

    public mutating func setMaster(_ slot: Slot) {
        let hasTarget = slot == .a ? !timesA.isEmpty : !timesB.isEmpty
        guard hasTarget, masterSlot != slot else { return }
        masterSlot = slot
        resetPlaybackRange()
        if mode == .locked { seek(activeIndex) }
    }

    public mutating func swapSlots() {
        swap(&timesA, &timesB)
        swap(&indexA, &indexB)
        swap(&syncIndexA, &syncIndexB)
        swap(&phaseEndIndexA, &phaseEndIndexB)
        resetPlaybackRange()
        if timesA.isEmpty || timesB.isEmpty {
            mode = .locked
        } else if mode == .adjustA {
            mode = .adjustB
        } else if mode == .adjustB {
            mode = .adjustA
        } else {
            seek(activeIndex)
        }
    }

    // MARK: - Phase timing

    public var phaseDurationAUs: Int64? {
        guard let end = phaseEndIndexA, timesA.indices.contains(end),
              timesA.indices.contains(syncIndexA), end > syncIndexA else { return nil }
        let delta = timesA[end] - timesA[syncIndexA]
        return delta > 0 ? delta : nil
    }

    public var phaseDurationBUs: Int64? {
        guard let end = phaseEndIndexB, timesB.indices.contains(end),
              timesB.indices.contains(syncIndexB), end > syncIndexB else { return nil }
        let delta = timesB[end] - timesB[syncIndexB]
        return delta > 0 ? delta : nil
    }

    public var phaseDeltaUs: Int64? {
        guard let a = phaseDurationAUs, let b = phaseDurationBUs else { return nil }
        return b - a
    }

    public var canNormalizePhase: Bool {
        phaseDurationAUs != nil && phaseDurationBUs != nil
    }

    public var activePhaseRatio: Double {
        guard phaseNormalized, mode == .locked,
              let durA = phaseDurationAUs, let durB = phaseDurationBUs,
              durA > 0, durB > 0 else { return 1.0 }
        return controlsB ? Double(durA) / Double(durB) : Double(durB) / Double(durA)
    }

    public var isPhaseNormalizedActive: Bool {
        phaseNormalized && canNormalizePhase && mode == .locked
    }

    public var phaseProgress: Double? {
        guard mode == .locked else { return nil }
        let dur = controlsB ? phaseDurationBUs : phaseDurationAUs
        guard let dur, dur > 0 else { return nil }
        let times = masterTimes
        let idx = masterIndex
        let sync = masterSync
        guard times.indices.contains(idx), times.indices.contains(sync) else { return nil }
        return Double(times[idx] - times[sync]) / Double(dur)
    }

    public mutating func setPhaseEnd(for slot: Slot, index: Int?) {
        let times = slot == .a ? timesA : timesB
        let sync = slot == .a ? syncIndexA : syncIndexB
        let valid: Int?
        if let index, times.indices.contains(index), index > sync, times[index] > times[sync] {
            valid = index
        } else {
            valid = nil
        }
        if slot == .a {
            phaseEndIndexA = valid
        } else {
            phaseEndIndexB = valid
        }
        if !canNormalizePhase {
            phaseNormalized = false
        } else if mode == .locked {
            seek(activeIndex)
        }
    }

    public mutating func clearPhases() {
        phaseEndIndexA = nil
        phaseEndIndexB = nil
        phaseNormalized = false
        if mode == .locked { seek(activeIndex) }
    }

    // MARK: - Playback ranges

    /// The common range contains only master frames with a target inside follower.
    /// Nearest-frame rounding would include a held frame at either boundary.
    public var commonRange: ClosedRange<Int>? {
        let mTimes = masterTimes
        let fTimes = followerTimes
        guard !mTimes.isEmpty, let first = fTimes.first, let last = fTimes.last else { return nil }
        let origin = mTimes[masterSync]
        let fOrigin = fTimes[followerSync]
        let ratio = activePhaseRatio
        let start = Double(first - fOrigin) / ratio
        let end = Double(last - fOrigin) / ratio
        func boundary(_ beyond: (Double) -> Bool) -> Int {
            var low = 0, high = mTimes.count
            while low < high {
                let mid = (low + high) / 2
                if beyond(Double(mTimes[mid] - origin)) { high = mid } else { low = mid + 1 }
            }
            return low
        }
        let low = boundary { $0 >= start }
        let high = boundary { $0 > end } - 1
        guard low <= high else { return low...low }
        return low...high
    }

    public var allowedRange: ClosedRange<Int> {
        if mode == .locked, commonOnly, let commonRange { return commonRange }
        return 0...activeLast
    }

    public var playbackRange: ClosedRange<Int> {
        let bounds = allowedRange
        guard mode == .locked else { return bounds }
        return (startMark ?? bounds.lowerBound)...(endMark ?? bounds.upperBound)
    }

    public var playbackStart: Int {
        let range = playbackRange
        return range.contains(activeIndex) && activeIndex < range.upperBound ? activeIndex : range.lowerBound
    }

    public var shouldRepeat: Bool { mode == .locked && repeating && playbackRange.count > 1 }

    public var canMarkStart: Bool {
        mode == .locked && allowedRange.contains(activeIndex) && activeIndex < playbackRange.upperBound
    }

    public var canMarkEnd: Bool {
        mode == .locked && allowedRange.contains(activeIndex) && activeIndex > playbackRange.lowerBound
    }

    public mutating func markStart() {
        if canMarkStart { startMark = activeIndex }
    }

    public mutating func markEnd() {
        if canMarkEnd { endMark = activeIndex }
    }

    public mutating func setCommonOnly(_ enabled: Bool) {
        guard mode == .locked else { return }
        if enabled {
            guard let commonRange, commonRange.count > 1 else { return }
            if let startMark, !commonRange.dropLast().contains(startMark) { self.startMark = nil }
            if let endMark, !commonRange.dropFirst().contains(endMark) { self.endMark = nil }
        }
        commonOnly = enabled
    }

    public mutating func resetPlaybackRange() {
        commonOnly = false
        repeating = false
        startMark = nil
        endMark = nil
    }

    public static let rates = PlaybackSpeed.supportedRates + [0.1]

    public static func hostDelayUs(_ delay: Int64, rate: Double) -> Int64 {
        if rate == 0.1 { return min(max(0, delay), Int64.max / 10) * 10 }
        return PlaybackSpeed.outputUs(sourceRelativeUs: delay, rate: rate)
    }

    public var controlsB: Bool {
        switch mode {
        case .adjustB: return true
        case .adjustA: return false
        case .locked: return timesA.isEmpty || (masterSlot == .b && !timesB.isEmpty)
        }
    }

    public var activeIndex: Int { controlsB ? indexB : indexA }
    public var activeSync: Int { controlsB ? syncIndexB : syncIndexA }
    public var activeLast: Int { max(0, (controlsB ? timesB.count : timesA.count) - 1) }
    public var relativeTimeUs: Int64 {
        DualVideoSyncTimeline.relativeTimeUs(
            frameIndex: activeIndex, frameTimesUs: controlsB ? timesB : timesA, syncIndex: activeSync
        )
    }

    public mutating func setTimes(_ times: [Int64], for slot: Slot, startingAt index: Int = 0) {
        resetPlaybackRange()
        let clamped = min(max(0, index), max(0, times.count - 1))
        switch slot {
        case .a:
            timesA = times
            indexA = clamped
            syncIndexA = 0
            phaseEndIndexA = nil
        case .b:
            timesB = times
            indexB = clamped
            syncIndexB = 0
            phaseEndIndexB = nil
        }
        if !canNormalizePhase { phaseNormalized = false }
        select(.locked)
    }

    public mutating func select(_ newMode: Mode) {
        mode = timesA.isEmpty || timesB.isEmpty ? .locked : newMode
        if mode == .locked { seek(activeIndex) }
    }

    public mutating func syncHere() {
        guard !timesA.isEmpty, !timesB.isEmpty else { return }
        resetPlaybackRange()
        phaseEndIndexA = nil
        phaseEndIndexB = nil
        phaseNormalized = false
        syncIndexA = indexA
        syncIndexB = indexB
        mode = .locked
    }

    public mutating func seek(_ target: Int) {
        let index = min(max(0, target), activeLast)
        if controlsB {
            indexB = index
            if mode == .locked && !timesA.isEmpty { indexA = pairedIndex(for: index) }
        } else {
            indexA = index
            if mode == .locked && !timesB.isEmpty { indexB = pairedIndex(for: index) }
        }
    }

    private func pairedIndex(for index: Int) -> Int {
        let ratio = activePhaseRatio
        if ratio == 1.0 {
            return DualVideoSyncTimeline.pairedIndex(
                forPrimaryIndex: index,
                primaryTimesUs: masterTimes,
                primarySyncIndex: masterSync,
                secondaryTimesUs: followerTimes,
                secondarySyncIndex: followerSync
            )
        }
        let mTimes = masterTimes
        let fTimes = followerTimes
        guard !mTimes.isEmpty, !fTimes.isEmpty else { return 0 }
        let clamped = min(max(0, index), mTimes.count - 1)
        let deltaUs = mTimes[clamped] - mTimes[masterSync]
        let scaledDelta = Int64((Double(deltaUs) * ratio).rounded())
        return DualVideoSyncTimeline.nearestIndex(targetUs: fTimes[followerSync] + scaledDelta, in: fTimes)
    }

    public var secondaryLimit: Limit {
        let mTimes = masterTimes
        let mIdx = masterIndex
        guard mTimes.indices.contains(mIdx) else { return .inside }
        return secondaryPosition(atPrimaryUs: mTimes[mIdx])?.limit ?? .inside
    }

    /// Quantization difference (µs) between the displayed follower frame and
    /// the ideal synced timestamp when inside the follower clip.
    public var residualOffsetUs: Int64? {
        guard mode == .locked, !timesA.isEmpty, !timesB.isEmpty else { return nil }
        let mTimes = masterTimes
        let fTimes = followerTimes
        let mIdx = masterIndex
        let fIdx = followerIndex
        guard mTimes.indices.contains(mIdx), fTimes.indices.contains(fIdx),
              let target = secondaryPosition(atPrimaryUs: mTimes[mIdx]),
              target.limit == .inside else { return nil }
        return fTimes[fIdx] - target.timeUs
    }

    /// Keep sub-frame offsets for native playback. Only stills snap to nearest PTS.
    public func secondaryPosition(atPrimaryUs time: Int64) -> SecondaryPosition? {
        let mTimes = masterTimes
        let fTimes = followerTimes
        let mSync = masterSync
        let fSync = followerSync
        guard mode == .locked, mTimes.indices.contains(mSync),
              fTimes.indices.contains(fSync),
              let first = fTimes.first, let last = fTimes.last else { return nil }
        let deltaUs = time - mTimes[mSync]
        let ratio = activePhaseRatio
        let scaledDelta = ratio == 1.0 ? deltaUs : Int64((Double(deltaUs) * ratio).rounded())
        let target = fTimes[fSync] + scaledDelta
        return SecondaryPosition(
            timeUs: min(max(target, first), last),
            delayUs: max(0, first - target),
            limit: target < first ? .before : (target > last ? .after : .inside)
        )
    }

    public func neighbors(for slot: Slot) -> [Int] {
        let paired = (slot != effectiveMasterSlot) && mode == .locked && !timesA.isEmpty && !timesB.isEmpty
        guard paired || (slot == effectiveMasterSlot) else { return [] }
        let current = slot == .a ? indexA : indexB
        return [activeIndex + 1, activeIndex - 1].compactMap { next in
            guard (0...activeLast).contains(next) else { return nil }
            let candidate = paired ? pairedIndex(for: next) : next
            return candidate == current ? nil : candidate
        }
    }
}

extension DualVideoNavigation {
    /// Fractions of the visible time window. A clip may extend beyond either
    /// edge, but the touch mapping always belongs to the controlling timeline.
    public struct Track: Sendable {
        public let clip: ClosedRange<Double>
        public let selection: ClosedRange<Double>?
        public let anchor: Double
        public let phaseEnd: Double?
        public let cursor: Double
        public let startUs: Double
        public let spanUs: Double
        fileprivate let times: [Int64]

        /// A zoomed strip can refine just the visible part of its own asset.
        public var detailRange: ClosedRange<Double>? {
            let width = clip.upperBound - clip.lowerBound
            guard width > 2, clip.lowerBound < 1, clip.upperBound > 0 else { return nil }
            return max(0, -clip.lowerBound / width)...min(1, (1 - clip.lowerBound) / width)
        }

        public func index(at fraction: Double) -> Int {
            let time = startUs + min(1, max(0, fraction)) * spanUs
            if time >= Double(times.last ?? 0) - Double(times[0]) { return times.count - 1 }
            return DualVideoSyncTimeline.nearestIndex(
                targetUs: times[0] + Int64(time.rounded()), in: times
            )
        }
    }

    /// During a drag, freeze the initial window so that the playhead follows
    /// the finger. When released, a zoomed window follows playback again.
    public func track(_ slot: Slot, zoom: Double, centeredOn initial: DualVideoNavigation? = nil) -> Track? {
        let ownTimes = slot == .a ? timesA : timesB
        guard let first = ownTimes.first, let last = ownTimes.last else { return nil }
        let both = !timesA.isEmpty && !timesB.isEmpty
        let linkedFollower = mode == .locked && both && slot != effectiveMasterSlot
        let useA = linkedFollower ? !controlsB : (slot == .a)
        let times = useA ? timesA : timesB
        let index = useA ? indexA : indexB
        let sync = useA ? syncIndexA : syncIndexB
        let center = initial.map { useA ? $0.indexA : $0.indexB } ?? index
        let duration = Double(times[times.count - 1] - times[0])
        let span = max(1, duration / min(12, max(1, zoom)))
        let middle = Double(times[times.indices.contains(center) ? center : index] - times[0])
        let start = max(0, min(duration - span, middle - span / 2))
        func position(_ i: Int) -> Double { (Double(times[i] - times[0]) - start) / span }

        let clip: ClosedRange<Double>
        if linkedFollower {
            let mSyncTime = times[sync]
            let fSyncTime = ownTimes[slot == .a ? syncIndexA : syncIndexB]
            let ratio = activePhaseRatio
            let originOnMaster = Double(mSyncTime - times[0]) + Double(first - fSyncTime) / ratio
            let endOnMaster = Double(mSyncTime - times[0]) + Double(last - fSyncTime) / ratio
            clip = duration == 0 ? 0.0...1.0 : ((originOnMaster - start) / span)...((endOnMaster - start) / span)
        } else {
            clip = duration == 0 ? 0.0...1.0 : (-start / span)...((Double(last - first) - start) / span)
        }

        let selection: ClosedRange<Double>?
        if mode == .locked && (startMark != nil || endMark != nil || commonOnly) {
            let range = playbackRange
            selection = position(range.lowerBound)...position(range.upperBound)
        } else {
            selection = nil
        }

        let ownPhaseEnd = slot == .a ? phaseEndIndexA : phaseEndIndexB
        let phaseEnd: Double?
        if let ownPhaseEnd, ownTimes.indices.contains(ownPhaseEnd),
           ownPhaseEnd > (slot == .a ? syncIndexA : syncIndexB) {
            if linkedFollower {
                let mSyncTime = times[sync]
                let fSyncTime = ownTimes[slot == .a ? syncIndexA : syncIndexB]
                let ratio = activePhaseRatio
                let endOnMaster = Double(mSyncTime - times[0]) + Double(ownTimes[ownPhaseEnd] - fSyncTime) / ratio
                phaseEnd = (endOnMaster - start) / span
            } else {
                phaseEnd = position(ownPhaseEnd)
            }
        } else {
            phaseEnd = nil
        }

        return Track(
            clip: clip,
            selection: selection,
            anchor: position(sync),
            phaseEnd: phaseEnd,
            cursor: min(1, max(0, position(index))),
            startUs: start,
            spanUs: span,
            times: times
        )
    }
}
