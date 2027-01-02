import Foundation

/// Encoder analysis pipeline (Slice 9B), ported from Kotlin
/// `EncoderAnalyzer`: physical timeline → metric transform → local cubic
/// kinematics → repetition segmentation → per-repetition quality audit
/// (gaps, uncertainty, confidence, residuals), ROM outliers and velocity
/// loss. The bounded-gap bridging used by live capture is included with
/// the same defaults (0 = strict offline behavior).
public enum EncoderAnalyzer {
    private static let maxBridgedGapUs: Int64 = 72_000
    private static let maxBridgedTurnaroundGapUs: Int64 = 45_000
    private static let maxBridgedMissingFraction = 0.12
    private static let turnaroundUncertainResidualM = 0.005
    private static let gravityMps2 = 9.80665

    /// Removes one repetition and re-derives ROM quality/velocity loss
    /// (Kotlin `removeRepetition` parity).
    public static func removeRepetition(analysis: EncoderAnalysis, ordinal: Int) throws -> EncoderAnalysis {
        guard analysis.repetitions.contains(where: { $0.ordinal == ordinal }) else {
            throw EncoderInputError("Repetition \(ordinal) does not exist.")
        }
        let retained = analysis.repetitions
            .filter { $0.ordinal != ordinal }
            .enumerated()
            .map { index, repetition -> EncoderRepetition in
                var reasons = repetition.reasons
                reasons.remove(.romOutlier)
                let quality: RepetitionQuality = (repetition.quality == .uncertain && reasons.isEmpty)
                    ? .valid : repetition.quality
                let metrics = repetition.metrics.filter { $0.key != .velocityLoss }
                return EncoderRepetition(
                    ordinal: index, startSample: repetition.startSample, endSample: repetition.endSample,
                    eccentricPhase: repetition.eccentricPhase, concentricPhase: repetition.concentricPhase,
                    quality: quality, reasons: reasons, metrics: metrics
                )
            }
        let recalculated = applyRomQuality(retained, config: analysis.config)
        let withVelocityLoss = applyVelocityLoss(recalculated)
        return analysis.withRepetitions(
            withVelocityLoss,
            warnings: EncoderAnalysisWarnings.derive(
                timingDecision: analysis.timingDecision, samples: analysis.samples, repetitions: withVelocityLoss)
        )
    }

    public static func analyze(
        setup: EncoderSetup,
        timingDecision: VideoTimingDecision,
        calibration: MetricCalibration,
        observations: [TrackingObservation],
        config: EncoderAnalysisConfig = EncoderAnalysisConfig(),
        maximumBridgedMissingFrames: Int = 0
    ) throws -> EncoderAnalysis {
        guard (0...8).contains(maximumBridgedMissingFrames) else {
            throw EncoderInputError("maximumBridgedMissingFrames must be in 0...8")
        }
        try config.validate()
        guard !observations.isEmpty else {
            throw EncoderInputError("Tracking contains no samples.")
        }
        let pts = observations.map(\.timestampUs)
        let timeline = try PhysicalTimeline.resolve(sourcePtsUs: pts, decision: timingDecision)
        guard let origin = observations.first(where: { $0.point != nil })?.point else {
            throw EncoderInputError("Tracking contains no valid positions.")
        }
        let rawMetric: [MetricPoint?] = observations.map { observation in
            observation.point.map { encoderMetricTransform(point: $0, origin: origin, calibration: calibration) }
        }
        let window = LocalPolynomialKinematics.windowForFps(effectiveFps: timeline.effectiveFps)
        let medianDelta = timeline.medianDeltaUs
        var block = 0
        var validOrdinals: [Int] = []
        var lokObservations: [LocalPolynomialKinematics.Observation] = []
        for ordinal in observations.indices {
            let time = timeline.timesUs[ordinal]
            let point = rawMetric[ordinal]
            if ordinal > 0, let medianDelta {
                let gap = timeline.gapsBeforeUs[ordinal]
                let splitsBlock: Bool
                if maximumBridgedMissingFrames == 0 {
                    splitsBlock = gap != nil && gap! * 2 > 3 * medianDelta
                } else {
                    splitsBlock = gap != nil && impliedMissingFrames(gap: gap!, frameIntervalUs: medianDelta) > maximumBridgedMissingFrames
                }
                if splitsBlock { block += 1 }
            }
            if let time, let point {
                validOrdinals.append(ordinal)
                lokObservations.append(LocalPolynomialKinematics.Observation(
                    timeUs: time, point: point, confidence: observations[ordinal].confidence, block: block))
            }
        }
        let estimates = LocalPolynomialKinematics.estimateAll(observations: lokObservations, windowSize: window)
        var estimateByOrdinal: [Int: LocalPolynomialKinematics.Estimate] = [:]
        var accelerationByOrdinal: [Int: Double] = [:]
        for (ordinal, estimate) in zip(validOrdinals, estimates) {
            if let estimate {
                estimateByOrdinal[ordinal] = estimate
                if estimate.accelerationY.isFinite {
                    accelerationByOrdinal[ordinal] = estimate.accelerationY
                }
            }
        }
        let samples: [EncoderSample] = observations.indices.map { ordinal in
            let observation = observations[ordinal]
            let estimate = estimateByOrdinal[ordinal]
            return EncoderSample(
                ordinal: ordinal,
                frameIndex: observation.frameIndex ?? ordinal,
                sourcePtsUs: observation.timestampUs,
                physicalTimeUs: timeline.timesUs[ordinal],
                rawPixelPoint: observation.point,
                rawMetricPoint: rawMetric[ordinal],
                smoothedMetricPoint: estimate?.point,
                velocityXMps: estimate?.velocityX,
                velocityYMps: estimate?.velocityY,
                confidence: observation.confidence,
                trackingStatus: observation.status,
                observationKind: observation.point == nil ? .missing : .measured,
                fitResidualM: estimate?.residualM,
                gapBeforeUs: timeline.gapsBeforeUs[ordinal]
            )
        }

        if !timingDecision.isReliable {
            return EncoderAnalysis(
                setup: setup, timingDecision: timingDecision, calibration: calibration,
                samples: samples, repetitions: [], effectiveFps: nil,
                smoothingWindowSamples: 0, velocityEnterMps: nil, velocityExitMps: nil,
                warnings: EncoderAnalysisWarnings.derive(timingDecision: timingDecision, samples: samples, repetitions: []),
                config: config
            )
        }

        let segmentation = RepetitionSegmenter.segment(exercise: setup.exercise, samples: samples, config: config)
        let unrecoveredMissing: Set<Int> = maximumBridgedMissingFrames == 0
            ? []
            : unrecoveredMissingOrdinals(samples: samples, maximumBridgedMissingFrames: maximumBridgedMissingFrames, medianDeltaUs: timeline.medianDeltaUs)
        var repetitions = segmentation.repetitions.enumerated().map { index, pair in
            buildRepetition(
                ordinal: index, exercise: setup.exercise,
                eccentric: pair.0, concentric: pair.1, samples: samples,
                accelerationByOrdinal: accelerationByOrdinal,
                medianDeltaUs: timeline.medianDeltaUs, knownEffectiveFps: timeline.effectiveFps,
                config: config, unrecoveredMissing: unrecoveredMissing,
                maximumBridgedMissingFrames: maximumBridgedMissingFrames
            )
        }
        repetitions = applyRomQuality(repetitions, config: config)
        repetitions = applyVelocityLoss(repetitions)
        return EncoderAnalysis(
            setup: setup, timingDecision: timingDecision, calibration: calibration,
            samples: samples, repetitions: repetitions,
            effectiveFps: timeline.effectiveFps, smoothingWindowSamples: window,
            velocityEnterMps: segmentation.velocityEnterMps, velocityExitMps: segmentation.velocityExitMps,
            warnings: EncoderAnalysisWarnings.derive(timingDecision: timingDecision, samples: samples, repetitions: repetitions),
            config: config
        )
    }

    // MARK: - Repetition building & quality audit

    private static func buildRepetition(
        ordinal: Int, exercise: EncoderExercise,
        eccentric: MovementPhase, concentric: MovementPhase,
        samples: [EncoderSample],
        accelerationByOrdinal: [Int: Double],
        medianDeltaUs: Int64?, knownEffectiveFps: Double?,
        config: EncoderAnalysisConfig, unrecoveredMissing: Set<Int>, maximumBridgedMissingFrames: Int
    ) -> EncoderRepetition {
        let start = min(eccentric.startSample, concentric.startSample)
        let end = max(eccentric.endSample, concentric.endSample)
        var reasons = Set<QualityReason>()
        let slice = Array(samples[start...end])
        let concentricSlice = Array(samples[concentric.startSample...concentric.endSample])
        let eccentricSlice = Array(samples[eccentric.startSample...eccentric.endSample])
        let qualitySlice = exercise.eccentricFirst ? slice : concentricSlice
        let qualityEnd = exercise.eccentricFirst ? end : concentric.endSample

        let sustainedUndeliveredGap = maximumBridgedMissingFrames > 0 && medianDeltaUs != nil
            && (1..<qualitySlice.count).contains { index in
                guard let gap = qualitySlice[index].gapBeforeUs else { return false }
                return impliedMissingFrames(gap: gap, frameIntervalUs: medianDeltaUs!) > maximumBridgedMissingFrames
            }
        let nextAfterQualityLost: Bool = {
            guard qualityEnd + 1 < samples.count else { return false }
            return maximumBridgedMissingFrames == 0
                ? samples[qualityEnd + 1].trackingStatus == .lost
                : unrecoveredMissing.contains(samples[qualityEnd + 1].ordinal)
        }()
        let trackingLost: Bool
        if maximumBridgedMissingFrames == 0 {
            trackingLost = qualitySlice.contains { $0.trackingStatus == .lost || $0.rawMetricPoint == nil }
                || (exercise.eccentricFirst && nextAfterQualityLost)
        } else {
            trackingLost = qualitySlice.contains { unrecoveredMissing.contains($0.ordinal) }
                || (exercise.eccentricFirst && nextAfterQualityLost)
                || sustainedUndeliveredGap
        }
        let eccentricTrackingLost: Bool
        if !exercise.eccentricFirst {
            eccentricTrackingLost = maximumBridgedMissingFrames == 0
                ? eccentricSlice.contains { $0.trackingStatus == .lost || $0.rawMetricPoint == nil }
                : eccentricSlice.contains { unrecoveredMissing.contains($0.ordinal) }
        } else {
            eccentricTrackingLost = false
        }
        if trackingLost { reasons.insert(.trackingLost) }

        let severeGap = medianDeltaUs.map { max(3 * $0, 100_000) }
        let moderateGap = medianDeltaUs.map { ($0 * 3) / 2 }
        let transitionStart = max(eccentric.startSample, concentric.startSample)
        let transitionEnd = min(eccentric.endSample, concentric.endSample)
        var bridgedExplicitInRep = 0
        var bridgedUndeliveredInRep = 0
        for (sliceIndex, sample) in qualitySlice.enumerated() {
            if maximumBridgedMissingFrames > 0
                && (sample.trackingStatus == .lost || sample.rawMetricPoint == nil)
                && !unrecoveredMissing.contains(sample.ordinal) {
                bridgedExplicitInRep += 1
            }
            guard sliceIndex > 0, let gap = sample.gapBeforeUs else { continue }
            let isTurnaround = exercise.eccentricFirst
                && sample.ordinal >= transitionEnd - 1 && sample.ordinal <= transitionStart + 1
            if maximumBridgedMissingFrames > 0, let medianDeltaUs {
                let impliedMissing = impliedMissingFrames(gap: gap, frameIntervalUs: medianDeltaUs)
                if sliceIndex > 0 && impliedMissing > 0 {
                    bridgedUndeliveredInRep += impliedMissing
                }
                let withinMidPhaseBudget = impliedMissing <= maximumBridgedMissingFrames && gap <= maxBridgedGapUs
                let withinTurnaroundBudget = impliedMissing <= min(1, maximumBridgedMissingFrames) && gap <= maxBridgedTurnaroundGapUs
                if isTurnaround ? withinTurnaroundBudget : withinMidPhaseBudget {
                    continue
                }
                if isTurnaround && withinMidPhaseBudget {
                    reasons.insert(.ptsGap)
                    continue
                }
            }
            if let severeGap, gap > severeGap { reasons.insert(.ptsGap) }
            else if let moderateGap, gap > moderateGap { reasons.insert(.ptsGap) }
            if isTurnaround, let moderateGap, gap > moderateGap {
                reasons.insert(.turnaroundGap)
            }
        }
        let totalBridgedMissing = bridgedExplicitInRep + bridgedUndeliveredInRep
        if maximumBridgedMissingFrames > 0 && totalBridgedMissing > 0 {
            let totalExpectedFrames = qualitySlice.count + bridgedUndeliveredInRep
            if Double(totalBridgedMissing) / Double(totalExpectedFrames) > maxBridgedMissingFraction {
                reasons.insert(.ptsGap)
            }
        }
        let uncertainFraction = Double(qualitySlice.filter { $0.trackingStatus == .uncertain }.count)
            / Double(qualitySlice.count)
        let turnaroundUncertainSamples: [EncoderSample] = exercise.eccentricFirst
            ? qualitySlice.filter { $0.trackingStatus == .uncertain && abs($0.ordinal - transitionStart) <= 1 }
            : []
        let meaningfulTurnaroundUncertainty = turnaroundUncertainSamples.count >= 2
            || turnaroundUncertainSamples.contains { sample in
                guard let residual = sample.fitResidualM else { return true }
                return residual > turnaroundUncertainResidualM || sample.confidence < config.minimumMedianConfidence
            }
        if uncertainFraction > config.maximumUncertainFraction || meaningfulTurnaroundUncertainty {
            reasons.insert(.uncertainTracking)
        }
        if median(qualitySlice.map(\.confidence)) < config.minimumMedianConfidence {
            reasons.insert(.lowConfidence)
        }
        let residuals = qualitySlice.compactMap(\.fitResidualM)
        if !residuals.isEmpty {
            let threshold = max(0.01, 6.0 * median(residuals))
            if residuals.contains(where: { $0 > threshold }) { reasons.insert(.discontinuity) }
        }
        let severe = reasons.contains(.trackingLost) || reasons.contains(.turnaroundGap)
            || (severeGap.map { sg in qualitySlice.dropFirst().contains { ($0.gapBeforeUs ?? 0) > sg } } ?? false)
        let quality: RepetitionQuality = severe ? .invalid : (reasons.isEmpty ? .valid : .uncertain)
        let metricValidity: MetricValidity = quality == .invalid ? .invalid : .valid
        let eccentricMetricValidity: MetricValidity = eccentricTrackingLost ? .invalid : metricValidity
        let eccentricReason: QualityReason? = eccentricTrackingLost ? .trackingLost : reasons.first
        let reason = reasons.first

        let concentricTime = durationSeconds(phase: concentric, samples: samples)
        let eccentricTime = durationSeconds(phase: eccentric, samples: samples)
        let concentricStart = samples[concentric.startSample].verticalPositionM
        let concentricEnd = samples[concentric.endSample].verticalPositionM
        let eccentricStart = samples[eccentric.startSample].verticalPositionM
        let eccentricEnd = samples[eccentric.endSample].verticalPositionM
        let mcv: Double? = (concentricTime > 0 && concentricStart != nil && concentricEnd != nil)
            ? ((concentricEnd! - concentricStart!) / concentricTime).takeIf { $0.isFinite && $0 > 0 }
            : nil
        let mpv: Double? = computeMpv(
            concentric: concentric,
            samples: samples,
            accelerationByOrdinal: accelerationByOrdinal,
            mcv: mcv
        )
        let mev: Double? = (eccentricTime > 0 && eccentricStart != nil && eccentricEnd != nil)
            ? ((eccentricEnd! - eccentricStart!) / eccentricTime).takeIf { $0.isFinite }
            : nil
        var positions = (exercise.eccentricFirst ? slice : concentricSlice).compactMap(\.verticalPositionM)
        if positions.isEmpty { positions = slice.compactMap(\.verticalPositionM) }
        let rom: Double? = positions.isEmpty ? nil : (positions.max()! - positions.min()!).takeIf { $0.isFinite }
        let peak: Double? = samples[concentric.startSample...concentric.endSample]
            .compactMap(\.verticalVelocityMps)
            .filter(\.isFinite)
            .max()
        let fps = knownEffectiveFps ?? effectiveFps(samples: samples)
        let peakValidity: MetricValidity
        if quality == .invalid || peak == nil {
            peakValidity = .invalid
        } else if let fps, fps >= 119.5 {
            peakValidity = .valid
        } else if let fps, fps >= 59.5 {
            peakValidity = .lowConfidence
        } else {
            peakValidity = .invalid
        }
        let firstPhase = eccentric.startSample < concentric.startSample ? eccentric : concentric
        let secondPhase = firstPhase == eccentric ? concentric : eccentric
        let pause = pauseSeconds(first: firstPhase, second: secondPhase, samples: samples, medianDeltaUs: medianDeltaUs)

        var metrics: [EncoderMetric] = []
        metrics.append(metric(key: .mcv, value: mcv, unit: .meterPerSecond, desiredValidity: metricValidity, reason: reason))
        metrics.append(metric(key: .mpv, value: mpv, unit: .meterPerSecond, desiredValidity: metricValidity, reason: reason))
        metrics.append(metric(
            key: .peakVelocity,
            value: peakValidity == .invalid ? nil : peak,
            unit: .meterPerSecond, desiredValidity: peakValidity,
            reason: peakValidity == .invalid ? (reason ?? .insufficientSamplingRate) : nil
        ))
        metrics.append(metric(key: .rom, value: rom, unit: .meter,
                              desiredValidity: rom == nil ? .invalid : metricValidity, reason: reason))
        metrics.append(metric(key: .concentricTime, value: (concentricTime > 0 && concentricTime.isFinite) ? concentricTime : nil,
                              unit: .second, desiredValidity: metricValidity, reason: reason))
        metrics.append(metric(key: .eccentricTime, value: (eccentricTime > 0 && eccentricTime.isFinite) ? eccentricTime : nil,
                              unit: .second, desiredValidity: eccentricMetricValidity, reason: eccentricReason))
        metrics.append(metric(key: .meanEccentricVelocity, value: mev, unit: .meterPerSecond,
                              desiredValidity: eccentricMetricValidity, reason: eccentricReason))
        if pause.isFinite && pause * 1_000_000.0 >= Double(config.pauseDurationUs) {
            metrics.append(metric(key: .pauseTime, value: pause, unit: .second, desiredValidity: metricValidity, reason: reason))
        }

        return EncoderRepetition(
            ordinal: ordinal, startSample: start, endSample: end,
            eccentricPhase: eccentric, concentricPhase: concentric,
            quality: quality, reasons: reasons, metrics: metrics
        )
    }

    private static func applyRomQuality(_ repetitions: [EncoderRepetition], config: EncoderAnalysisConfig) -> [EncoderRepetition] {
        let provisional = repetitions.filter { $0.quality == .valid }
        guard provisional.count >= 3 else { return repetitions }
        let roms = provisional.compactMap { $0.metric(.rom)?.value }
        guard !roms.isEmpty else { return repetitions }
        let medianRom = median(roms)
        guard medianRom > 0 else { return repetitions }
        return repetitions.map { repetition in
            guard repetition.quality == .valid,
                  let rom = repetition.metric(.rom)?.value,
                  abs(rom - medianRom) / medianRom > config.romOutlierFraction else { return repetition }
            var reasons = repetition.reasons
            reasons.insert(.romOutlier)
            return repetition.withQuality(.uncertain, reasons: reasons)
        }
    }

    private static func applyVelocityLoss(_ repetitions: [EncoderRepetition]) -> [EncoderRepetition] {
        var best: Double?
        return repetitions.map { repetition in
            let mcv = repetition.metric(.mcv)?.value
            let eligible = repetition.quality == .valid && (mcv ?? 0) > 0
            let velocityLoss: Double?
            if eligible, let mcv {
                best = max(best ?? mcv, mcv)
                velocityLoss = 100.0 * ((best ?? mcv) - mcv) / (best ?? mcv)
            } else {
                velocityLoss = nil
            }
            let lossMetric = EncoderMetric(
                key: .velocityLoss, value: velocityLoss, unit: .percent,
                validity: velocityLoss == nil ? .invalid : .valid,
                reason: velocityLoss == nil ? repetition.reasons.first : nil
            )
            return repetition.withMetrics(repetition.metrics + [lossMetric])
        }
    }

    private static func metric(
        key: EncoderMetricKey, value: Double?, unit: EncoderMetricUnit,
        desiredValidity: MetricValidity, reason: QualityReason?
    ) -> EncoderMetric {
        let validity: MetricValidity = value == nil ? .invalid : desiredValidity
        return EncoderMetric(
            key: key, value: validity == .invalid ? nil : value,
            unit: unit, validity: validity, reason: reason
        )
    }

    /// Mean propulsive velocity (Sánchez-Medina et al., 2010): average upward velocity
    /// from concentric onset until acceleration first drops to or below -g after peak velocity.
    private static func computeMpv(
        concentric: MovementPhase,
        samples: [EncoderSample],
        accelerationByOrdinal: [Int: Double],
        mcv: Double?
    ) -> Double? {
        guard let mcv, mcv.isFinite, mcv > 0 else { return nil }
        var peakIndex: Int?
        var peakVel = -Double.infinity
        for i in concentric.startSample...concentric.endSample {
            guard let v = samples[i].verticalVelocityMps, v.isFinite else { continue }
            if peakIndex == nil || v > peakVel {
                peakVel = v
                peakIndex = i
            }
        }
        guard let peakIdx = peakIndex else { return mcv }
        guard peakIdx < concentric.endSample else { return mcv }
        var propEnd: Int?
        for i in (peakIdx + 1)...concentric.endSample {
            let ay: Double?
            if let est = accelerationByOrdinal[i], est.isFinite {
                ay = est
            } else if let vNow = samples[i].verticalVelocityMps,
                      let vPrev = samples[i - 1].verticalVelocityMps,
                      let tNow = samples[i].physicalTimeUs,
                      let tPrev = samples[i - 1].physicalTimeUs,
                      tNow > tPrev {
                let dtSec = Double(tNow - tPrev) / 1_000_000.0
                ay = dtSec > 0 ? (vNow - vPrev) / dtSec : nil
            } else {
                ay = nil
            }
            if let ay, ay.isFinite, ay <= -gravityMps2 {
                propEnd = max(peakIdx, i - 1)
                break
            }
        }
        guard let endIdx = propEnd else { return mcv }
        guard let tStart = samples[concentric.startSample].physicalTimeUs,
              let tEnd = samples[endIdx].physicalTimeUs,
              let yStart = samples[concentric.startSample].verticalPositionM,
              let yEnd = samples[endIdx].verticalPositionM else { return mcv }
        let propTime = Double(tEnd - tStart) / 1_000_000.0
        let propDisp = yEnd - yStart
        guard propTime > 0, propDisp > 0 else { return mcv }
        let raw = propDisp / propTime
        return (raw.isFinite && raw > 0) ? max(raw, mcv) : mcv
    }

    private static func durationSeconds(phase: MovementPhase, samples: [EncoderSample]) -> Double {
        guard let start = samples[phase.startSample].physicalTimeUs,
              let end = samples[phase.endSample].physicalTimeUs else { return 0 }
        return Double(end - start) / 1_000_000.0
    }

    private static func pauseSeconds(
        first: MovementPhase, second: MovementPhase,
        samples: [EncoderSample], medianDeltaUs: Int64?
    ) -> Double {
        guard let firstEnd = samples[first.endSample].physicalTimeUs,
              let secondStart = samples[second.startSample].physicalTimeUs else { return 0 }
        return Double(max(secondStart - firstEnd - (medianDeltaUs ?? 0), 0)) / 1_000_000.0
    }

    private static func effectiveFps(samples: [EncoderSample]) -> Double? {
        let times = samples.compactMap(\.physicalTimeUs)
        guard times.count >= 2 else { return nil }
        let deltas = zip(times, times.dropFirst()).map { $1 - $0 }
        guard let medianDelta = PhysicalTimeline.medianLong(deltas), medianDelta > 0 else { return nil }
        return 1_000_000.0 / Double(medianDelta)
    }

    private static func unrecoveredMissingOrdinals(
        samples: [EncoderSample], maximumBridgedMissingFrames: Int, medianDeltaUs: Int64?
    ) -> Set<Int> {
        let missing = samples.indices.filter {
            samples[$0].trackingStatus == .lost || samples[$0].rawMetricPoint == nil
        }
        if missing.isEmpty { return [] }
        var unrecovered = Set<Int>()
        var runStart = 0
        while runStart < missing.count {
            var runEnd = runStart
            while runEnd + 1 < missing.count && missing[runEnd + 1] == missing[runEnd] + 1 { runEnd += 1 }
            let firstMissing = missing[runStart]
            let lastMissing = missing[runEnd]
            let totalMissing = missingFramesAcrossRun(
                samples: samples, firstMissing: firstMissing, lastMissing: lastMissing, medianDeltaUs: medianDeltaUs)
            let span = runSpanUs(samples: samples, firstMissing: firstMissing, lastMissing: lastMissing)
            if totalMissing == nil || totalMissing! > maximumBridgedMissingFrames
                || (span != nil && span! > maxBridgedGapUs) {
                for index in runStart...runEnd { unrecovered.insert(missing[index]) }
            }
            runStart = runEnd + 1
        }
        return unrecovered
    }

    private static func runSpanUs(samples: [EncoderSample], firstMissing: Int, lastMissing: Int) -> Int64? {
        guard firstMissing > 0, let prev = samples[firstMissing - 1].physicalTimeUs,
              lastMissing + 1 < samples.count, let next = samples[lastMissing + 1].physicalTimeUs,
              next - prev > 0 else { return nil }
        return next - prev
    }

    private static func missingFramesAcrossRun(
        samples: [EncoderSample], firstMissing: Int, lastMissing: Int, medianDeltaUs: Int64?
    ) -> Int? {
        let runLength = lastMissing - firstMissing + 1
        guard firstMissing > 0 else { return runLength }
        guard lastMissing + 1 < samples.count else { return nil }
        guard let prevTime = samples[firstMissing - 1].physicalTimeUs,
              let nextTime = samples[lastMissing + 1].physicalTimeUs else { return runLength }
        guard let medianDeltaUs, medianDeltaUs > 0, nextTime > prevTime else { return runLength }
        let intervals = Int((Double(nextTime - prevTime) / Double(medianDeltaUs)).rounded())
        return max(runLength, intervals - 1)
    }

    private static func impliedMissingFrames(gap: Int64, frameIntervalUs: Int64) -> Int {
        if frameIntervalUs <= 0 { return 0 }
        return max(Int((Double(gap) / Double(frameIntervalUs)).rounded()) - 1, 0)
    }

    private static func median(_ values: [Double]) -> Double {
        RepetitionSegmenter.median(values)
    }
}

private extension Double {
    func takeIf(_ predicate: (Double) -> Bool) -> Double? {
        predicate(self) ? self : nil
    }
}

/// Pixel → metric transform (Kotlin `MetricCalibrator.transform`): y flips
/// up unless a perspective model rectifies the plane.
public func encoderMetricTransform(
    point: TrackingPoint, origin: TrackingPoint, calibration: MetricCalibration
) -> MetricPoint {
    let dx = point.x - origin.x
    let dy = point.y - origin.y
    if let perspective = calibration.perspective {
        let m = perspective.displacementToMeters(dxPx: dx, dyPx: dy, referenceLengthM: calibration.referenceLengthM)
        return MetricPoint(x: m.x, y: m.y)
    }
    return MetricPoint(x: dx * calibration.metersPerPixel, y: -dy * calibration.metersPerPixel)
}
