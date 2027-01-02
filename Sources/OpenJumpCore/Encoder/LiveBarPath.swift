import Foundation

/// Online movement phase emitted by `LiveEncoderEngine`.
public enum LiveMovementPhase: String, CaseIterable, Codable, Sendable {
    case idle = "IDLE"
    case eccentric = "ECCENTRIC"
    case concentric = "CONCENTRIC"
}

/// One metric sample along a single repetition's barbell trajectory.
public struct LiveBarPathPoint: Equatable, Sendable {
    public let xMeters: Double
    public let yMeters: Double
    public let velocityYMps: Double
    public let phase: LiveMovementPhase

    public init(xMeters: Double, yMeters: Double, velocityYMps: Double, phase: LiveMovementPhase) {
        self.xMeters = xMeters
        self.yMeters = yMeters
        self.velocityYMps = velocityYMps
        self.phase = phase
    }
}

/// Render-ready X–Y barbell path snapshot centered on the repetition start `(0, 0)`.
public struct LiveBarPathSnapshot: Equatable, Sendable {
    public let points: [LiveBarPathPoint]
    /// Total horizontal peak-to-peak excursion across the repetition (meters).
    public let horizontalDriftMeters: Double
    public let maxPositiveXMeters: Double
    public let maxNegativeXMeters: Double

    public init(
        points: [LiveBarPathPoint],
        horizontalDriftMeters: Double,
        maxPositiveXMeters: Double,
        maxNegativeXMeters: Double
    ) {
        self.points = points
        self.horizontalDriftMeters = horizontalDriftMeters
        self.maxPositiveXMeters = maxPositiveXMeters
        self.maxNegativeXMeters = maxNegativeXMeters
    }
}

/// Pure-Swift extractor and normalizer for barbell X–Y trajectories.
public enum LiveBarPathAnalyzer {
    /// Normalizes raw metric points around the first sample's origin and computes horizontal drift.
    public static func fromPoints(_ raw: [LiveBarPathPoint]) -> LiveBarPathSnapshot? {
        guard raw.count >= 3 else { return nil }
        let originX = raw[0].xMeters
        let originY = raw[0].yMeters
        var minX = 0.0
        var maxX = 0.0
        var normalized: [LiveBarPathPoint] = []
        normalized.reserveCapacity(raw.count)
        for pt in raw {
            let rx = pt.xMeters - originX
            let ry = pt.yMeters - originY
            if rx < minX { minX = rx }
            if rx > maxX { maxX = rx }
            normalized.append(LiveBarPathPoint(
                xMeters: rx,
                yMeters: ry,
                velocityYMps: pt.velocityYMps,
                phase: pt.phase
            ))
        }
        return LiveBarPathSnapshot(
            points: normalized,
            horizontalDriftMeters: max(maxX - minX, 0.0),
            maxPositiveXMeters: max(maxX, 0.0),
            maxNegativeXMeters: abs(min(minX, 0.0))
        )
    }

    /// Extracts the last valid repetition's X–Y trajectory from a canonical `EncoderAnalysis`.
    public static func fromAnalysis(_ analysis: EncoderAnalysis) -> LiveBarPathSnapshot? {
        guard let targetRep = analysis.validRepetitions.last ?? analysis.repetitions.last,
              !analysis.samples.isEmpty else { return nil }
        let lastIdx = analysis.samples.count - 1
        let start = min(max(targetRep.startSample, 0), lastIdx)
        let end = min(max(targetRep.endSample, start), lastIdx)
        let concStart = targetRep.concentricPhase.startSample
        let concEnd = targetRep.concentricPhase.endSample
        var raw: [LiveBarPathPoint] = []
        raw.reserveCapacity(end - start + 1)
        for idx in start...end {
            let sample = analysis.samples[idx]
            guard let pt = sample.smoothedMetricPoint ?? sample.rawMetricPoint else { continue }
            let phase: LiveMovementPhase = (idx >= concStart && idx <= concEnd) ? .concentric : .eccentric
            raw.append(LiveBarPathPoint(
                xMeters: pt.x,
                yMeters: pt.y,
                velocityYMps: sample.velocityYMps ?? 0.0,
                phase: phase
            ))
        }
        return fromPoints(raw)
    }
}
