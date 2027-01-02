import Foundation

/// Repetition segmentation (Slice 9B), ported from Kotlin
/// `RepetitionSegmenter`: MAD-based noise-adaptive velocity hysteresis
/// (enter/exit), direction holds, minimum phase duration/displacement,
/// stationary intervals, concentric-first trailing-descent completion and
/// the Olympic pull segmentation (scoop merge, return-to-start-zone gate).
public enum RepetitionSegmenter {
    private static let maximumVelocityEnterMps = 0.15
    private static let concentricFirstMinDisplacementM = 0.12
    private static let olympicCleanMinPullDisplacementM = 0.30
    private static let olympicSnatchMinPullDisplacementM = 0.40
    private static let olympicMinPullPeakVelocityMps = 0.55
    private static let olympicScoopMaxDipDurationUs: Int64 = 120_000
    private static let olympicScoopMaxGapUs: Int64 = 180_000
    private static let olympicScoopMaxDipDisplacementM = 0.06
    private static let olympicScoopMinHigherApexM = 0.05
    private static let olympicScoopMinSecondPullVelocityRatio = 0.75
    private static let olympicReturnDescentRomFraction = 0.55
    private static let olympicReturnLargeDescentRomFraction = 0.72
    private static let olympicReturnDescentMinElapsedUs: Int64 = 1_000_000
    private static let olympicStartZoneRomFraction = 0.35

    public struct StationaryInterval: Equatable, Sendable {
        public let startSample: Int
        public let endSample: Int
        public init(startSample: Int, endSample: Int) {
            self.startSample = startSample; self.endSample = endSample
        }
    }

    public struct Segmentation: Equatable, Sendable {
        /// Canonical (eccentric, concentric) pairs in exercise order semantics.
        public let repetitions: [(MovementPhase, MovementPhase)]
        public let stationaryIntervals: [StationaryInterval]
        public let velocityEnterMps: Double
        public let velocityExitMps: Double

        public static func == (lhs: Segmentation, rhs: Segmentation) -> Bool {
            lhs.repetitions.count == rhs.repetitions.count
                && zip(lhs.repetitions, rhs.repetitions).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
                && lhs.stationaryIntervals == rhs.stationaryIntervals
                && lhs.velocityEnterMps == rhs.velocityEnterMps
                && lhs.velocityExitMps == rhs.velocityExitMps
        }
    }

    private struct Run {
        var direction: MovementDirection
        var start: Int
        var end: Int
    }

    public static func segment(
        exercise: EncoderExercise,
        samples: [EncoderSample],
        config: EncoderAnalysisConfig
    ) -> Segmentation {
        let velocities = samples.compactMap(\.verticalVelocityMps)
        if velocities.isEmpty {
            return Segmentation(
                repetitions: [], stationaryIntervals: [],
                velocityEnterMps: config.minimumVelocityMps,
                velocityExitMps: config.minimumVelocityMps * config.exitRatio
            )
        }
        let lowMotionLimit = percentile(velocities.map { abs($0) }, 0.25)
        let lowMotion = velocities.filter { abs($0) <= lowMotionLimit }
        let sigmaLowMotion = 1.4826 * mad(lowMotion)
        let sigmaHighFreq: Double
        if velocities.count >= 5 {
            let secondDiffs: [Double] = (0..<(velocities.count - 2)).map { idx in
                let v2: Double = velocities[idx + 2]
                let v1: Double = 2.0 * velocities[idx + 1]
                let v0: Double = velocities[idx]
                return v2 - v1 + v0
            }
            sigmaHighFreq = 1.4826 * mad(secondDiffs) / (6.0).squareRoot()
        } else {
            sigmaHighFreq = sigmaLowMotion
        }
        let sigmaNoise = min(sigmaLowMotion, sigmaHighFreq)
        let enter = min(
            max(config.minimumVelocityMps, config.noiseMultiplier * sigmaNoise),
            max(config.minimumVelocityMps, maximumVelocityEnterMps)
        )
        let exit = enter * config.exitRatio
        let medianDelta = medianLong(samples.compactMap(\.physicalTimeUs).zipWithNext { $1 - $0 })
            ?? config.minimumDirectionHoldUs
        let holdUs = max(config.minimumDirectionHoldUs, 2 * medianDelta)
        let rawRuns = directionalRuns(
            samples: samples,
            enter: enter,
            exit: exit,
            holdUs: holdUs,
            stationaryCloseUs: config.stationaryDurationUs
        )
        let stationary = stationaryIntervals(samples: samples, exit: exit, minimumDurationUs: config.stationaryDurationUs)

        if exercise.movementPattern == .olympicPull {
            let pairs = segmentOlympicPull(exercise: exercise, samples: samples, rawRuns: rawRuns, config: config)
            return Segmentation(repetitions: pairs, stationaryIntervals: stationary,
                                velocityEnterMps: enter, velocityExitMps: exit)
        }

        let minPhaseDisplacementM = exercise.eccentricFirst
            ? config.minimumPhaseDisplacementM
            : max(config.minimumPhaseDisplacementM, concentricFirstMinDisplacementM)
        let runs = rawRuns.filter { phaseIsLargeEnough($0, samples: samples, config: config, minimumDisplacementM: minPhaseDisplacementM) }

        let expectedFirst: MovementDirection = exercise.eccentricFirst ? .down : .up
        let expectedSecond: MovementDirection = exercise.eccentricFirst ? .up : .down
        var pairs: [(MovementPhase, MovementPhase)] = []
        var index = 0
        while index < runs.count - 1 {
            let first = runs[index]
            let second = runs[index + 1]
            if first.direction == expectedFirst && second.direction == expectedSecond {
                let firstPhase = MovementPhase(direction: first.direction, startSample: first.start, endSample: first.end)
                let secondPhase = MovementPhase(direction: second.direction, startSample: second.start, endSample: second.end)
                pairs.append(exercise.eccentricFirst ? (firstPhase, secondPhase) : (secondPhase, firstPhase))
                index += 2
            } else {
                index += 1
            }
        }
        if !exercise.eccentricFirst && index == runs.count - 1 {
            let trailing = runs[index]
            if trailing.direction == .up {
                let partialDescent = rawRuns.first { candidate in
                    candidate.direction == .down && candidate.start > trailing.end
                        && phaseIsLargeEnough(candidate, samples: samples, config: config,
                                              minimumDisplacementM: config.minimumPhaseDisplacementM)
                }
                if let partialDescent {
                    pairs.append((
                        MovementPhase(direction: .down, startSample: partialDescent.start, endSample: partialDescent.end),
                        MovementPhase(direction: .up, startSample: trailing.start, endSample: trailing.end)
                    ))
                }
            }
        }
        func concDisp(_ pair: (MovementPhase, MovementPhase)) -> Double {
            guard let startY = samples[pair.1.startSample].verticalPositionM,
                  let endY = samples[pair.1.endSample].verticalPositionM else { return 0 }
            return abs(endY - startY)
        }
        let maxDisp = pairs.map(concDisp).max() ?? 0
        if maxDisp >= 0.15 {
            let minRealDisp = max(0.08, 0.25 * maxDisp)
            pairs = pairs.filter { concDisp($0) >= minRealDisp }
        }
        return Segmentation(repetitions: pairs, stationaryIntervals: stationary,
                            velocityEnterMps: enter, velocityExitMps: exit)
    }

    // MARK: - Directional runs with hysteresis + hold

    private static func directionalRuns(
        samples: [EncoderSample], enter: Double, exit: Double, holdUs: Int64, stationaryCloseUs: Int64
    ) -> [Run] {
        var runs: [Run] = []
        var current: MovementDirection?
        var currentStart = -1
        var lastActive = -1
        var inactiveSinceUs: Int64?
        var candidate: MovementDirection?
        var candidateStart = -1

        func directionAt(_ index: Int) -> MovementDirection? {
            guard let velocity = samples[index].verticalVelocityMps else { return nil }
            if velocity >= enter { return .up }
            if velocity <= -enter { return .down }
            return nil
        }

        for index in samples.indices {
            guard let time = samples[index].physicalTimeUs else { continue }
            let strong = directionAt(index)
            if current == nil {
                if strong == nil {
                    candidate = nil
                    continue
                }
                if candidate != strong {
                    candidate = strong
                    candidateStart = index
                }
                let startTime = samples[candidateStart].physicalTimeUs ?? time
                if time - startTime >= holdUs {
                    current = strong
                    currentStart = candidateStart
                    lastActive = index
                    inactiveSinceUs = nil
                    candidate = nil
                }
                continue
            }
            let currentDir = current!
            let velocity = samples[index].verticalVelocityMps
            let activeInCurrent = velocity.map {
                (currentDir == .up && $0 >= exit) || (currentDir == .down && $0 <= -exit)
            } ?? false
            if activeInCurrent {
                let pausedLongEnough = inactiveSinceUs.map { time - $0 >= holdUs } ?? false
                if !pausedLongEnough || strong == currentDir {
                    lastActive = index
                    inactiveSinceUs = nil
                }
            } else if inactiveSinceUs == nil {
                inactiveSinceUs = time
            }
            if let idleStart = inactiveSinceUs, time - idleStart >= stationaryCloseUs {
                if lastActive >= currentStart {
                    runs.append(Run(direction: currentDir, start: currentStart, end: lastActive))
                }
                current = nil
                currentStart = -1
                lastActive = -1
                inactiveSinceUs = nil
                candidate = nil
                if let strong {
                    candidate = strong
                    candidateStart = index
                }
                continue
            }
            if strong == nil || strong == currentDir {
                candidate = nil
                continue
            }
            if candidate != strong {
                candidate = strong
                candidateStart = index
            }
            let candidateTime = samples[candidateStart].physicalTimeUs ?? time
            if time - candidateTime >= holdUs {
                if lastActive >= currentStart {
                    runs.append(Run(direction: currentDir, start: currentStart, end: lastActive))
                }
                current = strong
                currentStart = candidateStart
                lastActive = index
                inactiveSinceUs = nil
                candidate = nil
            }
        }
        if let current, lastActive >= currentStart {
            runs.append(Run(direction: current, start: currentStart, end: lastActive))
        }
        return runs
    }

    private static func stationaryIntervals(samples: [EncoderSample], exit: Double, minimumDurationUs: Int64) -> [StationaryInterval] {
        var result: [StationaryInterval] = []
        var start = -1
        func close(end: Int) {
            if start < 0 || end < start { return }
            let startTime = samples[start].physicalTimeUs
            let endTime = samples[end].physicalTimeUs
            let positions = samples[start...end].compactMap(\.verticalPositionM)
            if let startTime, let endTime, endTime - startTime >= minimumDurationUs,
               !positions.isEmpty, (positions.max()! - positions.min()!) <= 0.01 {
                result.append(StationaryInterval(startSample: start, endSample: end))
            }
            start = -1
        }
        for index in samples.indices {
            let stationary = samples[index].verticalVelocityMps.map { abs($0) <= exit } ?? false
            if stationary && start < 0 { start = index }
            if !stationary && start >= 0 { close(end: index - 1) }
        }
        if start >= 0 { close(end: samples.count - 1) }
        return result
    }

    private static func phaseIsLargeEnough(
        _ run: Run, samples: [EncoderSample], config: EncoderAnalysisConfig, minimumDisplacementM: Double
    ) -> Bool {
        guard let startTime = samples[run.start].physicalTimeUs,
              let endTime = samples[run.end].physicalTimeUs,
              let startPosition = samples[run.start].verticalPositionM,
              let endPosition = samples[run.end].verticalPositionM else { return false }
        return endTime - startTime >= config.minimumPhaseDurationUs
            && abs(endPosition - startPosition) >= minimumDisplacementM
    }

    // MARK: - Olympic pull segmentation

    private static func segmentOlympicPull(
        exercise: EncoderExercise, samples: [EncoderSample], rawRuns: [Run], config: EncoderAnalysisConfig
    ) -> [(MovementPhase, MovementPhase)] {
        if rawRuns.isEmpty { return [] }
        let mergedRuns = mergeScoopInterruptions(runs: rawRuns, samples: samples)
        let minPullDisplacementM = max(
            config.minimumPhaseDisplacementM,
            exercise == .snatch ? olympicSnatchMinPullDisplacementM : olympicCleanMinPullDisplacementM
        )

        var acceptedPulls: [Run] = []
        var lastPullStartY = 0.0
        var lastPullApexY = 0.0
        var lastPullRom = 0.0
        var lastPullEndTimeUs: Int64?
        var returnedToStartZone = true

        for run in mergedRuns {
            if run.direction == .down {
                if !acceptedPulls.isEmpty && !returnedToStartZone {
                    let runMinY = minPosition(in: run, samples: samples)
                    let runStartY = maxPosition(in: run, samples: samples)
                    let runEndTimeUs = samples[run.end].physicalTimeUs
                    let elapsedSincePull: Int64 = (runEndTimeUs != nil && lastPullEndTimeUs != nil)
                        ? runEndTimeUs! - lastPullEndTimeUs! : Int64.max
                    let descentFromApex = runMinY.map { lastPullApexY - $0 } ?? 0.0
                    let runDrop = (runMinY != nil && runStartY != nil) ? runStartY! - runMinY! : 0.0
                    let reachedStartZone = runMinY.map {
                        $0 <= lastPullStartY + lastPullRom * olympicStartZoneRomFraction } ?? false
                    let veryLargeDescent = descentFromApex >= lastPullRom * olympicReturnLargeDescentRomFraction
                        && runDrop >= lastPullRom * olympicReturnDescentRomFraction
                    let settledResetDescent = elapsedSincePull >= olympicReturnDescentMinElapsedUs
                        && descentFromApex >= lastPullRom * olympicReturnDescentRomFraction
                        && runDrop >= lastPullRom * (olympicReturnDescentRomFraction * 0.85)
                    if reachedStartZone || veryLargeDescent || settledResetDescent {
                        returnedToStartZone = true
                    }
                }
                continue
            }
            if !returnedToStartZone {
                if let startY = minPosition(in: run, samples: samples),
                   startY <= lastPullStartY + lastPullRom * olympicStartZoneRomFraction {
                    returnedToStartZone = true
                } else {
                    continue
                }
            }
            if isOlympicPullCandidate(run, samples: samples, config: config, minPullDisplacementM: minPullDisplacementM),
               let startY = minPosition(in: run, samples: samples),
               let apexY = maxPosition(in: run, samples: samples) {
                acceptedPulls.append(run)
                lastPullStartY = startY
                lastPullApexY = apexY
                lastPullRom = max(apexY - startY, minPullDisplacementM)
                lastPullEndTimeUs = samples[run.end].physicalTimeUs
                returnedToStartZone = false
            }
        }

        if acceptedPulls.isEmpty { return [] }
        var pairs: [(MovementPhase, MovementPhase)] = []
        for i in acceptedPulls.indices {
            let pull = acceptedPulls[i]
            let nextPullStart = i + 1 < acceptedPulls.count ? acceptedPulls[i + 1].start : samples.count
            let concentricPhase = MovementPhase(direction: .up, startSample: pull.start, endSample: pull.end)
            let candidates = rawRuns.filter {
                $0.direction == .down && $0.start > pull.end && $0.end < nextPullStart
                    && phaseIsLargeEnough($0, samples: samples, config: config, minimumDisplacementM: config.minimumPhaseDisplacementM)
            }
            let bestDown = candidates.max(by: { runDisplacementM($0, samples: samples) < runDisplacementM($1, samples: samples) })
                ?? rawRuns.first { $0.direction == .down && $0.start > pull.end && $0.end < nextPullStart }
            let eccentricPhase: MovementPhase?
            if let bestDown {
                eccentricPhase = MovementPhase(direction: .down, startSample: bestDown.start, endSample: bestDown.end)
            } else if pull.end + 1 < nextPullStart {
                eccentricPhase = MovementPhase(
                    direction: .down, startSample: pull.end + 1,
                    endSample: max(nextPullStart - 1, pull.end + 1)
                )
            } else {
                eccentricPhase = nil
            }
            if let eccentricPhase {
                pairs.append((eccentricPhase, concentricPhase))
            }
        }
        return pairs
    }

    private static func mergeScoopInterruptions(runs: [Run], samples: [EncoderSample]) -> [Run] {
        if runs.count < 3 { return runs }
        var result: [Run] = []
        var i = 0
        while i < runs.count {
            var current = runs[i]
            while current.direction == .up && i + 2 < runs.count {
                let dip = runs[i + 1]
                let nextUp = runs[i + 2]
                if dip.direction == .down && nextUp.direction == .up {
                    let currentEndTime = samples[current.end].physicalTimeUs
                    let dipStartTime = samples[dip.start].physicalTimeUs
                    let dipEndTime = samples[dip.end].physicalTimeUs
                    let nextUpStartTime = samples[nextUp.start].physicalTimeUs
                    let dipDurationUs: Int64 = (dipStartTime != nil && dipEndTime != nil)
                        ? dipEndTime! - dipStartTime! : Int64.max
                    let totalGapUs: Int64 = (currentEndTime != nil && nextUpStartTime != nil)
                        ? nextUpStartTime! - currentEndTime! : Int64.max
                    let dipDisp = runDisplacementM(dip, samples: samples)
                    let prevApex = maxPosition(in: current, samples: samples)
                    let nextApex = maxPosition(in: nextUp, samples: samples)
                    let currentPeakVy = peakVelocity(in: current, samples: samples)
                    let nextPeakVy = peakVelocity(in: nextUp, samples: samples)
                    let isBriefScoop = totalGapUs <= olympicScoopMaxGapUs
                        && dipDurationUs <= olympicScoopMaxDipDurationUs
                        && dipDisp <= olympicScoopMaxDipDisplacementM
                        && prevApex != nil && nextApex != nil
                        && nextApex! > prevApex! + olympicScoopMinHigherApexM
                        && currentPeakVy != nil && nextPeakVy != nil
                        && nextPeakVy! >= max(olympicMinPullPeakVelocityMps,
                                              currentPeakVy! * olympicScoopMinSecondPullVelocityRatio)
                    if isBriefScoop {
                        current = Run(direction: .up, start: current.start, end: nextUp.end)
                        i += 2
                        continue
                    }
                }
                break
            }
            result.append(current)
            i += 1
        }
        return result
    }

    private static func isOlympicPullCandidate(
        _ run: Run, samples: [EncoderSample], config: EncoderAnalysisConfig, minPullDisplacementM: Double
    ) -> Bool {
        guard let startTime = samples[run.start].physicalTimeUs,
              let endTime = samples[run.end].physicalTimeUs,
              endTime - startTime >= config.minimumPhaseDurationUs,
              let startPos = minPosition(in: run, samples: samples),
              let endPos = maxPosition(in: run, samples: samples),
              endPos - startPos >= minPullDisplacementM,
              let peakVy = peakVelocity(in: run, samples: samples) else { return false }
        return peakVy >= olympicMinPullPeakVelocityMps
    }

    private static func runDisplacementM(_ run: Run, samples: [EncoderSample]) -> Double {
        guard let lo = minPosition(in: run, samples: samples),
              let hi = maxPosition(in: run, samples: samples) else { return 0 }
        return max(hi - lo, 0)
    }

    private static func minPosition(in run: Run, samples: [EncoderSample]) -> Double? {
        samples[run.start...run.end].compactMap(\.verticalPositionM).min()
    }

    private static func maxPosition(in run: Run, samples: [EncoderSample]) -> Double? {
        samples[run.start...run.end].compactMap(\.verticalPositionM).max()
    }

    private static func peakVelocity(in run: Run, samples: [EncoderSample]) -> Double? {
        samples[run.start...run.end].compactMap(\.verticalVelocityMps).max()
    }

    // MARK: - Stats

    private static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = min(max(Int(Double(sorted.count - 1) * fraction), 0), sorted.count - 1)
        return sorted[index]
    }

    private static func mad(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let center = median(values)
        return median(values.map { abs($0 - center) })
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
    }

    private static func medianLong(_ values: [Int64]) -> Int64? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }
}

private extension Array {
    func zipWithNext<T>(_ transform: (Element, Element) -> T) -> [T] {
        guard count > 1 else { return [] }
        return (1..<count).map { transform(self[$0 - 1], self[$0]) }
    }
}
