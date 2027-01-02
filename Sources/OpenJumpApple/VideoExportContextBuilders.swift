#if os(iOS)
import Foundation
import OpenJumpCore

/// Builds the rich export context for a jump result (fresh or saved).
enum JumpVideoExportContextBuilder {
    static func make(
        protocolKey: SavedProtocol,
        metrics: [SavedMetric],
        events: [JumpEventMark],
        athlete: Athlete?,
        recordedAt: Date,
        notes: String?,
        videoURL: URL,
        frameTimesUs: [Int64],
        durationUs: Int64,
        presentationSize: (width: Int, height: Int),
        language: AppLanguage,
        locale: Locale,
        units: UnitProfile
    ) -> VideoExportContext? {
        guard let primary = ProtocolPresentation.primaryMetric(in: metrics, protocolKey: protocolKey),
              presentationSize.width > 0, presentationSize.height > 0 else { return nil }
        let times = frameTimesUs.sorted()
        let firstPts = times.first ?? 0
        let medianDelta: Int64 = {
            guard times.count >= 2 else { return 0 }
            let deltas = zip(times.dropFirst(), times).map { max($0.0 - $0.1, 1) }.sorted()
            return deltas[deltas.count / 2]
        }()
        let computedDuration = max(durationUs, (times.last ?? firstPts) - firstPts + max(medianDelta, 0))
        guard computedDuration > 0 else { return nil }
        let frameIndex = times.isEmpty ? nil : try? VideoFrameIndex(
            frameTimesUs: times,
            durationUs: computedDuration,
            width: presentationSize.width,
            height: presentationSize.height,
            rotationDegrees: 0,
            nominalFrameRate: medianDelta > 0 ? 1_000_000.0 / Double(medianDelta) : nil
        )

        let primaryParts = formattedMetricParts(primary, units: units, locale: locale)
        let secondaryMetrics = metrics
            .filter { $0.ordinal != primary.ordinal }
            .prefix(3)
            .map { metric in
                VideoHudMetricText(
                    label: metricName(metric.key, language: language),
                    value: formattedMetricParts(metric, units: units, locale: locale).combined
                )
            }

        let estimates = JumpEstimates.calculate(
            protocolKey: protocolKey,
            metrics: metrics,
            athlete: athlete.map { AthleteAnthropometrics(athlete: $0) } ?? AthleteAnthropometrics()
        )
        let estimateByKey = Dictionary(uniqueKeysWithValues: estimates.map { ($0.key, $0) })
        var powerMetrics: [VideoHudMetricText] = []
        if let peak = estimateByKey["ESTIMATED_PEAK_POWER_SAYERS_W"] {
            powerMetrics.append(VideoHudMetricText(
                label: AppText.string("videoExport.power.peakShort", language: language),
                value: formattedMetric(peak, units: units, locale: locale)
            ))
        }
        if let relative = estimateByKey["ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG"] {
            powerMetrics.append(VideoHudMetricText(
                label: AppText.string("videoExport.power.relativeShort", language: language),
                value: formattedMetric(relative, units: units, locale: locale)
            ))
        }
        let powerNote = powerMetrics.isEmpty ? nil : AppText.string("videoExport.power.sayersNote", language: language)

        let takeoff = events.first { $0.kind == .takeoff }?.ptsUs
        let landing = events.last { $0.kind == .landing }?.ptsUs
        let orderedEvents = events.sorted { $0.ptsUs < $1.ptsUs }
        let firstEvent = orderedEvents.first?.ptsUs
        let lastEvent = orderedEvents.last?.ptsUs
        let heightCm = metrics.first { $0.key == "HEIGHT_CM" }?.value
        let timeline = VideoHudJumpTimeline(
            takeoffPtsUs: takeoff,
            landingPtsUs: landing,
            readyLabel: AppText.string("videoExport.ready", language: language),
            inFlightLabel: AppText.string("videoExport.inFlight", language: language),
            landedLabel: AppText.string("videoExport.landed", language: language),
            firstEventPtsUs: firstEvent,
            lastEventPtsUs: lastEvent,
            heightM: heightCm.map { $0 / 100.0 },
            heightUnit: units.shortLength,
            locale: locale
        )
        let subtitle = AppText.string(
            protocolKey == .horizontal ? "videoExport.method.manual" : "videoExport.method.flight",
            language: language
        )
        let spec = VideoHudSpec(
            title: AppText.string(protocolKey.titleKey, language: language),
            subtitle: subtitle,
            primaryLabel: metricName(primary.key, language: language),
            primaryValue: primaryParts.combined,
            secondaryMetrics: Array(secondaryMetrics),
            estimatedPowerMetrics: powerMetrics,
            estimatedPowerNote: powerNote,
            athleteName: athlete?.name,
            dateLabel: formattedExportDate(recordedAt, locale: locale),
            jumpTimeline: timeline
        )

        let jumpClip: VideoExportJumpClip? = {
            guard let first = firstEvent, let last = lastEvent else { return nil }
            return VideoExportJumpClip(firstEventPtsUs: min(first, last), lastEventPtsUs: max(first, last))
        }()
        let previewPts: Int64 = {
            if let takeoff, let landing, landing > takeoff {
                return takeoff + (landing - takeoff) / 2
            }
            if let takeoff { return takeoff }
            if let firstEvent, let lastEvent {
                return firstEvent + (lastEvent - firstEvent) / 2
            }
            return firstPts
        }()
        let timestamp = Int(Date().timeIntervalSince1970)
        let defaultScope: VideoExportDefaultScope = (jumpClip != nil && frameIndex != nil) ? .jumpOnly : .full
        return VideoExportContext(
            url: videoURL,
            durationUs: computedDuration,
            sourceStartUs: firstPts,
            presentationSize: presentationSize,
            timeline: nil,
            frameIndex: frameIndex,
            hudSpec: spec,
            jumpClip: jumpClip,
            encoderClips: [],
            trackedFirstFrameIndex: nil,
            trackedLastFrameIndex: nil,
            defaultScope: defaultScope,
            previewPtsUs: previewPts,
            suggestedFileName: "openjump_jump_\(timestamp).mp4",
            isEncoder: false
        )
    }
}

/// Builds the rich export context for an encoder result (fresh or saved).
enum EncoderVideoExportContextBuilder {
    static func make(
        analysis: EncoderAnalysis,
        videoURL: URL,
        inspection: EncoderVideoTracker.VideoInspection,
        athlete: Athlete?,
        recordedAt: Date,
        language: AppLanguage,
        locale: Locale,
        units: UnitProfile
    ) -> VideoExportContext? {
        guard inspection.width > 0, inspection.height > 0, !inspection.frameTimesUs.isEmpty else { return nil }
        let samples = analysis.samples
        let times = inspection.frameTimesUs
        let firstPts = times.first ?? 0
        let lastPts = samples.last?.sourcePtsUs ?? times.last ?? firstPts
        let durationUs = max(inspection.durationUs, lastPts + 1, (times.last ?? firstPts) + 1)
        let frameIndex = try? VideoFrameIndex(
            frameTimesUs: times,
            durationUs: durationUs,
            width: inspection.width,
            height: inspection.height,
            rotationDegrees: 0
        )
        let speedSymbol = units.speed == .metersPerSecond ? "m/s" : "ft/s"
        let posSymbol = units.shortLength == .cm ? "cm" : "in"
        func speedLabel(_ value: Double) -> String {
            let converted = MeasurementPresentation.speed(value, as: units.speed)
            return "\(EncoderParse.format(converted, locale: locale, decimals: 2)) \(speedSymbol)"
        }
        func displaySpeed(_ value: Double) -> String {
            EncoderParse.format(MeasurementPresentation.speed(value, as: units.speed), locale: locale, decimals: 2)
        }
        func romLabel(_ meters: Double) -> String {
            formattedShortLength(meters * 100, unit: units.shortLength, locale: locale).combined
        }
        func velocityLossText(_ value: Double) -> String {
            let magnitude = abs(value)
            return "-\(EncoderParse.format(magnitude, locale: locale, decimals: 1))%"
        }

        let validReps = analysis.repetitions.filter { $0.quality == .valid }
        let lastIndex = max(samples.count - 1, 0)
        let repSampleSlices: [(rep: EncoderRepetition, lo: Int, hi: Int)] = validReps.compactMap { rep in
            guard !samples.isEmpty else { return nil }
            let lo = min(max(rep.startSample, 0), lastIndex)
            let hi = min(max(rep.endSample, lo), lastIndex)
            return (rep, lo, hi)
        }
        let allVelocities = repSampleSlices.flatMap { slice in
            samples[slice.lo...slice.hi].compactMap { $0.verticalVelocityMps }.filter(\.isFinite)
        }
        let allPositions = repSampleSlices.flatMap { slice in
            samples[slice.lo...slice.hi].compactMap { $0.verticalPositionM }.filter(\.isFinite)
        }
        let bestPeakVel = validReps
            .compactMap { $0.metric(.peakVelocity)?.value }
            .filter { $0.isFinite }
            .max()
            ?? allVelocities.max()?.clampedToNonNegative()
            ?? 0
        let rawMaxVel = max(allVelocities.max() ?? 0, bestPeakVel, 0.25)
        let rawMinVel: Double
        if analysis.setup.exercise.eccentricFirst {
            rawMinVel = min(allVelocities.min() ?? 0, -0.15)
        } else {
            let observedMin = min(allVelocities.min() ?? 0, -0.15)
            rawMinVel = max(observedMin, -rawMaxVel * 0.85)
        }
        let chartMaxVel = rawMaxVel * 1.12
        let chartMinVel = rawMinVel * 1.12
        let minPos = allPositions.min() ?? 0
        let posSpan = max((allPositions.max() ?? 0) - minPos, 0.05)

        let repSegments: [VideoHudEncoderRepSegment] = repSampleSlices.map { slice in
            let rep = slice.rep
            let startPts = samples[slice.lo].sourcePtsUs
            let endPts = samples[slice.hi].sourcePtsUs
            let mcvValue = rep.metric(.mcv)?.value
            let mcvText = mcvValue.map(speedLabel) ?? "—"
            let vlossMetric = rep.metric(.velocityLoss)
            let vlossLabel: String? = {
                guard validReps.count >= 2,
                      let value = vlossMetric?.value, value.isFinite else { return nil }
                return velocityLossText(value)
            }()
            var secondary: [VideoHudMetricText] = []
            if let pv = rep.metric(.peakVelocity)?.value, pv.isFinite {
                secondary.append(VideoHudMetricText(
                    label: AppText.string("videoExport.metric.pv", language: language),
                    value: speedLabel(pv)
                ))
            }
            if let loss = vlossLabel {
                secondary.append(VideoHudMetricText(
                    label: AppText.string("videoExport.metric.vl", language: language),
                    value: loss
                ))
            }
            if let rom = rep.metric(.rom)?.value, rom.isFinite {
                secondary.append(VideoHudMetricText(
                    label: AppText.string("videoExport.metric.rom", language: language),
                    value: romLabel(rom)
                ))
            }
            let repDuration = max(endPts - startPts, 1)
            let rawPoints: [VideoHudRepTelemetryPoint] = (slice.lo...slice.hi).compactMap { index in
                let sample = samples[index]
                guard let velocity = sample.verticalVelocityMps, velocity.isFinite else { return nil }
                let progress = Double(sample.sourcePtsUs - startPts) / Double(repDuration)
                let normalizedPos: Double
                if let position = sample.verticalPositionM, position.isFinite {
                    normalizedPos = (position - minPos) / posSpan
                } else {
                    normalizedPos = 0.5
                }
                return VideoHudRepTelemetryPoint(
                    progress: min(max(progress, 0), 1),
                    velocityMps: velocity,
                    normalizedPosition: min(max(normalizedPos, 0), 1)
                )
            }
            return VideoHudEncoderRepSegment(
                repNumber: rep.ordinal + 1,
                startPtsUs: startPts,
                endPtsUs: endPts,
                mcvLabel: mcvText,
                mcvMps: mcvValue.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                velocityLossLabel: vlossLabel,
                secondaryMetrics: secondary,
                telemetryPoints: {
                    // Peak-preserving visual decimation for the HUD chart:
                    // 48 samples for velocity plus 24 for normalized position,
                    // unioned (≤72). Original samples are carried unchanged,
                    // so both velocity spikes and the position apex survive.
                    let selected = ChartDownsampler.selectedIndices(
                        xs: rawPoints.map(\.progress),
                        series: [
                            rawPoints.map(\.velocityMps),
                            rawPoints.map(\.normalizedPosition),
                        ],
                        budgets: [48, 24]
                    )
                    return selected.map { rawPoints[$0] }
                }()
            )
        }

        let velocitySamples: [VideoHudEncoderVelocitySample] = samples.compactMap { sample in
            guard let velocity = sample.verticalVelocityMps, velocity.isFinite else { return nil }
            return VideoHudEncoderVelocitySample(
                ptsUs: sample.sourcePtsUs,
                speedLabel: speedLabel(abs(velocity)),
                verticalVelocityMps: velocity
            )
        }

        let bestMcv = analysis.bestMcv
        let primaryValue = bestMcv.map(speedLabel) ?? "—"
        let secondaryMetrics: [VideoHudMetricText] = {
            var metrics: [VideoHudMetricText] = []
            if let bestPeak = validReps.compactMap({ $0.metric(.peakVelocity)?.value }).filter(\.isFinite).max() {
                metrics.append(VideoHudMetricText(
                    label: AppText.string("videoExport.metric.pv", language: language),
                    value: speedLabel(bestPeak)
                ))
            }
            if validReps.count >= 2,
               let loss = validReps.last?.metric(.velocityLoss)?.value, loss.isFinite {
                metrics.append(VideoHudMetricText(
                    label: AppText.string("videoExport.metric.vl", language: language),
                    value: velocityLossText(loss)
                ))
            }
            let roms = validReps.compactMap { $0.metric(.rom)?.value }.filter(\.isFinite)
            if !roms.isEmpty {
                let average = roms.reduce(0, +) / Double(roms.count)
                metrics.append(VideoHudMetricText(
                    label: AppText.string("videoExport.metric.rom", language: language),
                    value: romLabel(average)
                ))
            }
            return metrics
        }()

        var estimatedPowerMetrics: [VideoHudMetricText] = []
        let power = LiveVbtMetrics.estimateSetBestPower(
            analysis: analysis,
            fallbackMcvMps: nil,
            fallbackPeakVelocityMps: nil,
            exercise: analysis.setup.exercise,
            loadKg: analysis.setup.loadKg,
            bodyWeightKg: athlete?.weightKg
        )
        if let power {
            estimatedPowerMetrics.append(VideoHudMetricText(
                label: AppText.string("videoExport.power.mean", language: language),
                value: "\(EncoderParse.format(power.meanPowerWatts, locale: locale, decimals: 0)) W"
            ))
            if let peak = power.peakPowerWatts {
                estimatedPowerMetrics.append(VideoHudMetricText(
                    label: AppText.string("videoExport.power.peak", language: language),
                    value: "\(EncoderParse.format(peak, locale: locale, decimals: 0)) W"
                ))
            }
        }
        let powerNote = estimatedPowerMetrics.isEmpty
            ? nil
            : AppText.string("videoExport.power.encoderNote", language: language)

        let previewPts: Int64 = {
            if let firstRep = repSampleSlices.first {
                if analysis.setup.exercise.eccentricFirst {
                    let start = samples[firstRep.lo].sourcePtsUs
                    let end = samples[firstRep.hi].sourcePtsUs
                    return start + Int64((Double(end - start) * 0.75).rounded())
                } else {
                    let startSample = min(max(firstRep.rep.concentricPhase.startSample, 0), lastIndex)
                    let endSample = min(max(firstRep.rep.concentricPhase.endSample, startSample), lastIndex)
                    let start = samples[startSample].sourcePtsUs
                    let end = samples[endSample].sourcePtsUs
                    return start + Int64((Double(end - start) * 0.55).rounded())
                }
            }
            if !samples.isEmpty {
                return samples[samples.count / 2].sourcePtsUs
            }
            return firstPts
        }()

        let loadText = formattedExportMass(analysis.setup.loadKg, units: units, locale: locale)
        let repsText = "\(validReps.count) \(AppText.string("encoder.tab.reps", language: language))"
        let subtitle = "\(loadText) · \(repsText)"
        let spec = VideoHudSpec(
            title: encoderExerciseName(analysis.setup.exercise, language: language),
            subtitle: subtitle,
            primaryLabel: AppText.string("encoder.bestMcv", language: language),
            primaryValue: primaryValue,
            secondaryMetrics: secondaryMetrics,
            estimatedPowerMetrics: estimatedPowerMetrics,
            estimatedPowerNote: powerNote,
            athleteName: athlete?.name,
            dateLabel: formattedExportDate(recordedAt, locale: locale),
            encoderReps: repSegments,
            encoderVelocitySamples: velocitySamples,
            repPrefix: AppText.string("encoder.repPrefix", language: language),
            totalReps: validReps.count,
            chartMaxVelMps: chartMaxVel,
            chartMinVelMps: chartMinVel,
            chartBestPeakVelMps: bestPeakVel,
            chartVelUnit: speedSymbol,
            chartPosUnit: posSymbol,
            chartPosRangeLabel: allPositions.count >= 2 ? romLabel(posSpan) : nil,
            chartMaxVelLabel: displaySpeed(chartMaxVel),
            chartBestPeakVelLabel: bestPeakVel > 0.05 ? displaySpeed(bestPeakVel) : nil
        )

        let encoderClips: [VideoExportRepClipSelection] = repSampleSlices.compactMap { slice in
            guard let mcv = slice.rep.metric(.mcv)?.value, mcv.isFinite, mcv > 0 else { return nil }
            return VideoExportRepClipSelection(
                repNumber: slice.rep.ordinal + 1,
                startPtsUs: samples[slice.lo].sourcePtsUs,
                endPtsUs: samples[slice.hi].sourcePtsUs,
                mcvMps: mcv
            )
        }
        let trackFirst = samples.map(\.frameIndex).min()
        let trackLast = samples.map(\.frameIndex).max()
        let timestamp = Int(Date().timeIntervalSince1970)
        return VideoExportContext(
            url: videoURL,
            durationUs: durationUs,
            sourceStartUs: firstPts,
            presentationSize: (width: inspection.width, height: inspection.height),
            timeline: try? TrajectoryTimeline(samples: samples.map {
                TrajectorySample(ptsUs: $0.sourcePtsUs, point: $0.rawPixelPoint, status: $0.trackingStatus)
            }),
            frameIndex: frameIndex,
            hudSpec: spec,
            jumpClip: nil,
            encoderClips: encoderClips,
            trackedFirstFrameIndex: trackFirst,
            trackedLastFrameIndex: trackLast,
            defaultScope: .full,
            previewPtsUs: previewPts,
            suggestedFileName: "openjump_encoder_\(timestamp).mp4",
            isEncoder: true
        )
    }
}

private extension Double {
    func clampedToNonNegative() -> Double { isFinite ? max(self, 0) : 0 }
}

func formattedExportDate(_ date: Date, locale: Locale) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
}

func formattedExportMass(_ kilograms: Double, units: UnitProfile, locale: Locale) -> String {
    let value = MeasurementPresentation.mass(kilograms, as: units.mass)
    let digits: ClosedRange<Int> = units.mass == .kilograms ? 0...1 : 0...1
    let number = value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    return "\(number) \(units.mass.rawValue)"
}
#endif
