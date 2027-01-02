import Foundation

// MARK: - Rich HUD spec (Android VideoHudSpec parity)

public struct VideoHudJumpTimeline: Equatable, Sendable {
    public let takeoffPtsUs: Int64?
    public let landingPtsUs: Int64?
    public let readyLabel: String
    public let inFlightLabel: String
    public let landedLabel: String
    /// Earliest marked event PTS, used for "Jump only" export clipping.
    public let firstEventPtsUs: Int64?
    /// Latest marked event PTS, used for "Jump only" export clipping.
    public let lastEventPtsUs: Int64?
    /// Total jump height (m) for the live parabola readout; nil hides it.
    public let heightM: Double?
    public let heightUnit: ShortLengthUnit
    public let locale: Locale

    public init(
        takeoffPtsUs: Int64?, landingPtsUs: Int64?,
        readyLabel: String, inFlightLabel: String, landedLabel: String,
        firstEventPtsUs: Int64? = nil, lastEventPtsUs: Int64? = nil,
        heightM: Double? = nil, heightUnit: ShortLengthUnit = .cm,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) {
        self.takeoffPtsUs = takeoffPtsUs
        self.landingPtsUs = landingPtsUs
        self.readyLabel = readyLabel
        self.inFlightLabel = inFlightLabel
        self.landedLabel = landedLabel
        self.firstEventPtsUs = firstEventPtsUs ?? takeoffPtsUs
        self.lastEventPtsUs = lastEventPtsUs ?? landingPtsUs ?? takeoffPtsUs
        self.heightM = heightM
        self.heightUnit = heightUnit
        self.locale = locale
    }
}

public struct VideoHudRepTelemetryPoint: Equatable, Sendable {
    /// Normalized time inside the repetition, 0...1.
    public let progress: Double
    /// Signed vertical velocity in m/s.
    public let velocityMps: Double
    /// Normalized vertical position, 0...1.
    public let normalizedPosition: Double

    public init(progress: Double, velocityMps: Double, normalizedPosition: Double) {
        self.progress = progress
        self.velocityMps = velocityMps
        self.normalizedPosition = normalizedPosition
    }
}

public struct VideoHudEncoderRepSegment: Equatable, Sendable {
    public let repNumber: Int
    public let startPtsUs: Int64
    public let endPtsUs: Int64
    public let mcvLabel: String
    public let mcvMps: Double?
    public let velocityLossLabel: String?
    /// Per-repetition secondary metrics (e.g. PV, VL, ROM) shown live.
    public let secondaryMetrics: [VideoHudMetricText]
    public let telemetryPoints: [VideoHudRepTelemetryPoint]

    public init(
        repNumber: Int, startPtsUs: Int64, endPtsUs: Int64, mcvLabel: String,
        mcvMps: Double? = nil, velocityLossLabel: String? = nil,
        secondaryMetrics: [VideoHudMetricText] = [],
        telemetryPoints: [VideoHudRepTelemetryPoint] = []
    ) {
        self.repNumber = repNumber
        self.startPtsUs = startPtsUs
        self.endPtsUs = endPtsUs
        self.mcvLabel = mcvLabel
        self.mcvMps = mcvMps
        self.velocityLossLabel = velocityLossLabel
        self.secondaryMetrics = secondaryMetrics
        self.telemetryPoints = telemetryPoints
    }
}

public struct VideoHudEncoderVelocitySample: Equatable, Sendable {
    public let ptsUs: Int64
    public let speedLabel: String
    public let verticalVelocityMps: Double

    public init(ptsUs: Int64, speedLabel: String, verticalVelocityMps: Double) {
        self.ptsUs = ptsUs
        self.speedLabel = speedLabel
        self.verticalVelocityMps = verticalVelocityMps
    }
}

/// Complete HUD specification for one exported video. Mirrors Android
/// `VideoHudSpec`: static header content plus dynamic jump/encoder overlays.
public struct VideoHudSpec: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let primaryLabel: String
    public let primaryValue: String
    public let secondaryMetrics: [VideoHudMetricText]
    public let estimatedPowerMetrics: [VideoHudMetricText]
    public let estimatedPowerNote: String?
    public let athleteName: String?
    public let dateLabel: String?
    public let jumpTimeline: VideoHudJumpTimeline?
    public let encoderReps: [VideoHudEncoderRepSegment]
    public let encoderVelocitySamples: [VideoHudEncoderVelocitySample]
    public let repPrefix: String
    public let totalReps: Int
    public let brandTitle: String
    public let chartMaxVelMps: Double
    public let chartMinVelMps: Double
    public let chartBestPeakVelMps: Double
    public let chartVelUnit: String
    public let chartPosUnit: String
    public let chartPosRangeLabel: String?
    public let chartMaxVelLabel: String?
    public let chartBestPeakVelLabel: String?

    public init(
        title: String,
        subtitle: String = "",
        primaryLabel: String,
        primaryValue: String,
        secondaryMetrics: [VideoHudMetricText] = [],
        estimatedPowerMetrics: [VideoHudMetricText] = [],
        estimatedPowerNote: String? = nil,
        athleteName: String? = nil,
        dateLabel: String? = nil,
        jumpTimeline: VideoHudJumpTimeline? = nil,
        encoderReps: [VideoHudEncoderRepSegment] = [],
        encoderVelocitySamples: [VideoHudEncoderVelocitySample] = [],
        repPrefix: String = "REP",
        totalReps: Int = 0,
        brandTitle: String = "OpenJump",
        chartMaxVelMps: Double = 0,
        chartMinVelMps: Double = 0,
        chartBestPeakVelMps: Double = 0,
        chartVelUnit: String = "m/s",
        chartPosUnit: String = "cm",
        chartPosRangeLabel: String? = nil,
        chartMaxVelLabel: String? = nil,
        chartBestPeakVelLabel: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.primaryLabel = primaryLabel
        self.primaryValue = primaryValue
        self.secondaryMetrics = secondaryMetrics
        self.estimatedPowerMetrics = estimatedPowerMetrics
        self.estimatedPowerNote = estimatedPowerNote
        self.athleteName = athleteName
        self.dateLabel = dateLabel
        self.jumpTimeline = jumpTimeline
        self.encoderReps = encoderReps
        self.encoderVelocitySamples = encoderVelocitySamples
        self.repPrefix = repPrefix
        self.totalReps = totalReps
        self.brandTitle = brandTitle
        self.chartMaxVelMps = chartMaxVelMps
        self.chartMinVelMps = chartMinVelMps
        self.chartBestPeakVelMps = chartBestPeakVelMps
        self.chartVelUnit = chartVelUnit
        self.chartPosUnit = chartPosUnit
        self.chartPosRangeLabel = chartPosRangeLabel
        self.chartMaxVelLabel = chartMaxVelLabel
        self.chartBestPeakVelLabel = chartBestPeakVelLabel
    }

    public var hasLiveTelemetryChart: Bool {
        encoderReps.contains { $0.telemetryPoints.count >= 2 }
            && chartMaxVelMps > chartMinVelMps
    }

    public var hasEstimatedPower: Bool {
        !estimatedPowerMetrics.isEmpty
    }
}

/// Dynamic HUD state resolved for one source PTS. Mirrors Android
/// `VideoHudFrameState` plus the iOS instantaneous jump height.
public struct VideoHudFrameState: Equatable, Sendable {
    public let statusBadge: String?
    public let statusTone: VideoHudPhaseTone
    public let primaryLabel: String
    public let primaryValue: String
    public let activeRepNumber: Int?
    public let totalReps: Int
    public let liveDetail: String?
    public let secondaryMetrics: [VideoHudMetricText]
    public let chartRepNumber: Int?
    public let chartPoints: [VideoHudRepTelemetryPoint]
    public let chartProgressBucket: Int
    public let instantaneousHeightText: String?
    public let flightElapsedS: Double?

    public init(
        statusBadge: String?, statusTone: VideoHudPhaseTone,
        primaryLabel: String, primaryValue: String,
        activeRepNumber: Int?, totalReps: Int, liveDetail: String?,
        secondaryMetrics: [VideoHudMetricText] = [],
        chartRepNumber: Int? = nil,
        chartPoints: [VideoHudRepTelemetryPoint] = [],
        chartProgressBucket: Int = -1,
        instantaneousHeightText: String? = nil,
        flightElapsedS: Double? = nil
    ) {
        self.statusBadge = statusBadge
        self.statusTone = statusTone
        self.primaryLabel = primaryLabel
        self.primaryValue = primaryValue
        self.activeRepNumber = activeRepNumber
        self.totalReps = totalReps
        self.liveDetail = liveDetail
        self.secondaryMetrics = secondaryMetrics
        self.chartRepNumber = chartRepNumber
        self.chartPoints = chartPoints
        self.chartProgressBucket = chartProgressBucket
        self.instantaneousHeightText = instantaneousHeightText
        self.flightElapsedS = flightElapsedS
    }
}

public extension VideoHudResolver {
    /// Rich frame state used by the export studio/renderer. Mirrors Android
    /// `resolveVideoHudFrameState` and keeps the iOS instantaneous height.
    static func frameState(spec: VideoHudSpec, atSourcePtsUs ptsUs: Int64) -> VideoHudFrameState {
        if let jump = spec.jumpTimeline, let takeoff = jump.takeoffPtsUs {
            if ptsUs < takeoff {
                return VideoHudFrameState(
                    statusBadge: jump.readyLabel, statusTone: .neutral,
                    primaryLabel: spec.primaryLabel, primaryValue: spec.primaryValue,
                    activeRepNumber: nil, totalReps: 0, liveDetail: nil
                )
            }
            if jump.landingPtsUs == nil || ptsUs < jump.landingPtsUs! {
                let elapsedS = Double(max(ptsUs - takeoff, 0)) / 1_000_000.0
                let quantized = (elapsedS * 100.0).rounded() / 100.0
                var heightM: Double?
                if let landing = jump.landingPtsUs, landing > takeoff, let totalHeightM = jump.heightM {
                    let fraction = min(max(Double(ptsUs - takeoff) / Double(landing - takeoff), 0), 1)
                    heightM = totalHeightM * 4.0 * fraction * (1.0 - fraction)
                }
                let heightText = heightM.map {
                    formattedShortLength($0 * 100, unit: jump.heightUnit, locale: jump.locale).combined
                }
                return VideoHudFrameState(
                    statusBadge: jump.inFlightLabel, statusTone: .active,
                    primaryLabel: spec.primaryLabel, primaryValue: spec.primaryValue,
                    activeRepNumber: nil, totalReps: 0,
                    liveDetail: "\(quantized.formatted(.number.precision(.fractionLength(2)).locale(jump.locale))) s",
                    instantaneousHeightText: heightText,
                    flightElapsedS: quantized
                )
            }
            return VideoHudFrameState(
                statusBadge: jump.landedLabel, statusTone: .complete,
                primaryLabel: spec.primaryLabel, primaryValue: spec.primaryValue,
                activeRepNumber: nil, totalReps: 0, liveDetail: nil
            )
        }

        if !spec.encoderReps.isEmpty {
            let activeRep = spec.encoderReps.last { ptsUs >= $0.startPtsUs && ptsUs <= $0.endPtsUs }
            let lastCompleted = spec.encoderReps.last { ptsUs > $0.endPtsUs }
            let displayRep = activeRep ?? lastCompleted
            let total = max(spec.totalReps, spec.encoderReps.count)
            let liveSample = spec.encoderVelocitySamples.last { $0.ptsUs <= ptsUs }
            let badge: String
            if let activeRep {
                badge = "\(spec.repPrefix) \(activeRep.repNumber)/\(total)"
            } else if let lastCompleted {
                badge = "\(spec.repPrefix) \(lastCompleted.repNumber)/\(total)"
            } else {
                badge = "\(spec.repPrefix) 0/\(total)"
            }
            let tone: VideoHudPhaseTone = activeRep != nil ? .active : (lastCompleted != nil ? .complete : .neutral)
            let primaryValue = displayRep?.mcvLabel ?? spec.primaryValue
            let liveDetail: String?
            if activeRep != nil, let liveSample, abs(liveSample.verticalVelocityMps) >= 0.05 {
                liveDetail = liveSample.speedLabel
            } else {
                liveDetail = displayRep?.velocityLossLabel
            }
            let activeSecondary: [VideoHudMetricText] = {
                if let metrics = displayRep?.secondaryMetrics, !metrics.isEmpty { return metrics }
                return spec.secondaryMetrics
            }()
            let chartPoints = displayRep?.telemetryPoints ?? []
            let bucket: Int
            if chartPoints.count < 2 {
                bucket = -1
            } else if let activeRep {
                let span = max(activeRep.endPtsUs - activeRep.startPtsUs, 1)
                let fraction = min(max(Double(ptsUs - activeRep.startPtsUs) / Double(span), 0), 1)
                bucket = min(max(Int((fraction * Double(chartProgressBuckets)).rounded()), 0), chartProgressBuckets)
            } else if lastCompleted != nil {
                bucket = chartProgressBuckets
            } else {
                bucket = -1
            }
            return VideoHudFrameState(
                statusBadge: badge, statusTone: tone,
                primaryLabel: spec.primaryLabel, primaryValue: primaryValue,
                activeRepNumber: displayRep?.repNumber, totalReps: total,
                liveDetail: liveDetail, secondaryMetrics: activeSecondary,
                chartRepNumber: displayRep?.repNumber, chartPoints: chartPoints,
                chartProgressBucket: bucket
            )
        }

        return VideoHudFrameState(
            statusBadge: nil, statusTone: .neutral,
            primaryLabel: spec.primaryLabel, primaryValue: spec.primaryValue,
            activeRepNumber: nil, totalReps: 0, liveDetail: nil,
            secondaryMetrics: spec.secondaryMetrics
        )
    }
}

// MARK: - Compatible export profile (Android CompatibleExportProfile parity)

public struct VideoExportProfile: Equatable, Sendable {
    public static let maxShortSidePx = 1080
    public let targetWidth: Int
    public let targetHeight: Int
    public let effectiveFrameRate: Int
    public let targetVideoBitrate: Int
    public let requiresDownscale: Bool

    public init(
        targetWidth: Int, targetHeight: Int, effectiveFrameRate: Int,
        targetVideoBitrate: Int, requiresDownscale: Bool = false
    ) {
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
        self.effectiveFrameRate = effectiveFrameRate
        self.targetVideoBitrate = targetVideoBitrate
        self.requiresDownscale = requiresDownscale
    }

    /// Scales the short side down to 1080 px (even dimensions) and picks a
    /// delivery-safe H.264 bitrate tier by target short side and frame rate.
    public static func make(presentationWidth: Int, presentationHeight: Int, fps: Double?) -> VideoExportProfile {
        let width = max(presentationWidth, 2)
        let height = max(presentationHeight, 2)
        let shortSide = min(width, height)
        var targetW = width
        var targetH = height
        if shortSide > maxShortSidePx {
            if width <= height {
                targetW = maxShortSidePx
                targetH = Int((Double(maxShortSidePx) * Double(height) / Double(width)).rounded())
            } else {
                targetH = maxShortSidePx
                targetW = Int((Double(maxShortSidePx) * Double(width) / Double(height)).rounded())
            }
        }
        let longSide = max(targetW, targetH)
        if longSide > VideoExportValidator.maxLongEdgePx {
            let scale = Double(VideoExportValidator.maxLongEdgePx) / Double(longSide)
            targetW = Int((Double(targetW) * scale).rounded(.down))
            targetH = Int((Double(targetH) * scale).rounded(.down))
        }
        targetW = max(2, targetW - (targetW % 2))
        targetH = max(2, targetH - (targetH % 2))
        let rate = (fps?.isFinite == true && (fps ?? 0) > 0) ? Int((fps ?? 30).rounded()) : 30
        let effectiveRate = max(rate, 1)
        let highFrameRate = effectiveRate > 30
        let targetShortSide = min(targetW, targetH)
        let bitrate: Int
        if targetShortSide >= 1000 {
            bitrate = highFrameRate ? 10_000_000 : 6_000_000
        } else if targetShortSide >= 700 {
            bitrate = highFrameRate ? 6_000_000 : 4_000_000
        } else {
            bitrate = highFrameRate ? 4_000_000 : 2_500_000
        }
        return VideoExportProfile(
            targetWidth: targetW, targetHeight: targetH,
            effectiveFrameRate: effectiveRate, targetVideoBitrate: bitrate,
            requiresDownscale: targetW != width || targetH != height
        )
    }
}

// MARK: - Audio track selection policy (Android ExportAudioTrackSelection parity)

public struct VideoExportAudioCandidate: Equatable, Sendable {
    public let mimeType: String?
    public let rendererSupported: Bool
    public init(mimeType: String?, rendererSupported: Bool) {
        self.mimeType = mimeType
        self.rendererSupported = rendererSupported
    }
}

public enum VideoExportAudioSelection {
    /// Chooses the default audio track when compatible with the exporter,
    /// otherwise the first compatible track in container order. Returns nil
    /// when no track can be carried, meaning the export is video-only.
    public static func select(
        defaultIndex: Int?,
        candidates: [VideoExportAudioCandidate],
        muxerSupportedMimeTypes: Set<String>
    ) -> Int? {
        func compatible(_ candidate: VideoExportAudioCandidate) -> Bool {
            guard let mime = candidate.mimeType else { return false }
            return candidate.rendererSupported && muxerSupportedMimeTypes.contains(mime)
        }
        let compatibleIndices = candidates.indices.filter { compatible(candidates[$0]) }
        guard !compatibleIndices.isEmpty else { return nil }
        if let defaultIndex, compatibleIndices.contains(defaultIndex) { return defaultIndex }
        return compatibleIndices.first
    }
}
