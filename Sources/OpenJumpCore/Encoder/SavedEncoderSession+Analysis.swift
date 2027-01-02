import Foundation

extension SavedEncoderSession {
    /// Rebuilds the read-only `EncoderAnalysis` graph used by history detail
    /// and share renderers. The persisted calibration is preferred; legacy
    /// rows without points fall back to the stored scale exactly like the
    /// previous view-layer reconstruction.
    public func makeAnalysis() -> EncoderAnalysis? {
        guard let calibration = reconstructedCalibration() else { return nil }
        guard let setup = try? EncoderSetup(exercise: exercise, loadKg: loadKg),
              let timing = try? VideoTimingDecision(mode: timingMode, slowMotionFactor: slowMotionFactor) else {
            return nil
        }
        return EncoderAnalysis(
            setup: setup,
            timingDecision: timing,
            calibration: calibration,
            samples: trace.map(\.asSample),
            repetitions: repetitions.map(\.asRepetition),
            effectiveFps: observedFps,
            smoothingWindowSamples: 0,
            velocityEnterMps: nil,
            velocityExitMps: nil,
            warnings: [],
            config: config
        )
    }

    private func reconstructedCalibration() -> MetricCalibration? {
        if let a = calibrationPointA, let b = calibrationPointB,
           let ref = referenceLengthM, let mpp = metersPerPixel,
           ref > 0, mpp > 0,
           let calibration = try? MetricCalibration(
               frameIndex: calibrationFrameIndex ?? 0,
               pointA: ImagePoint(x: a.x, y: a.y),
               pointB: ImagePoint(x: b.x, y: b.y),
               referenceLengthM: ref,
               metersPerPixel: mpp
           ) {
            return calibration
        }
        let fallbackMpp = (metersPerPixel.flatMap { $0 > 0 ? $0 : nil }) ?? 0.004
        let fallbackRef = (referenceLengthM.flatMap { $0 > 0 ? $0 : nil }) ?? (fallbackMpp * 100.0)
        return try? MetricCalibration(
            frameIndex: max(calibrationFrameIndex ?? 0, 0),
            pointA: ImagePoint(x: 0, y: 0),
            pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: fallbackRef,
            metersPerPixel: fallbackMpp
        )
    }
}
