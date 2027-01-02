import Foundation

/// HUD model for video export (Slice 10A): export options, collision-free
/// overlay layout geometry (ported from Kotlin `computeVideoOverlayLayout`)
/// and per-PTS HUD snapshots for jumps (phase / instantaneous height /
/// flight time) and encoder reps (rep / velocity / ROM).
public enum VideoOverlayCorner: String, CaseIterable, Codable, Hashable, Sendable {
    case topLeft = "TOP_LEFT"
    case topRight = "TOP_RIGHT"
    case bottomLeft = "BOTTOM_LEFT"
    case bottomRight = "BOTTOM_RIGHT"
}

/// Trajectory overlay scope: reset at every repetition or draw the whole set
/// path cumulatively. Mirrors Android `VideoTrajectoryMode`.
public enum VideoTrajectoryMode: String, CaseIterable, Codable, Hashable, Sendable {
    case perRep = "PER_REP"
    case fullSet = "FULL_SET"
}

public struct VideoExportOptions: Equatable, Sendable {
    public var showHud: Bool = true
    public var showTrajectory: Bool = true
    public var showLogo: Bool = true
    public var colorblindMode: Bool = false
    public var clipRange: VideoExportClipRange?
    public var logoCorner: VideoOverlayCorner = .topLeft
    public var hudCorner: VideoOverlayCorner = .bottomLeft
    /// Trajectory trail window in microseconds (default 600 ms estela).
    public var trajectoryWindowUs: Int64 = 600_000
    /// Android parity: per-rep reset or full-set cumulative trajectory path.
    public var trajectoryMode: VideoTrajectoryMode = .perRep
    /// Encoder live velocity/position chart inside the HUD.
    public var showLiveChart: Bool = true
    /// Sayers/LVP estimated power row inside the HUD.
    public var includeEstimatedPower: Bool = true
    /// Athlete name row inside the HUD.
    public var includeAthleteName: Bool = false
    /// Light HUD palette (shared with the image share card theme in the studio).
    public var lightTheme: Bool = false
    /// Presentation speed: 1×, 0.5× or 0.25× (see `PlaybackSpeed`). Slow-motion
    /// exports stretch output timestamps and omit audio; HUD/trajectory remain
    /// keyed to the original source timestamps.
    public var playbackRate: Double = 1.0

    public init(
        showHud: Bool = true, showTrajectory: Bool = true, showLogo: Bool = true,
        colorblindMode: Bool = false, clipRange: VideoExportClipRange? = nil,
        logoCorner: VideoOverlayCorner = .topLeft, hudCorner: VideoOverlayCorner = .bottomLeft,
        trajectoryWindowUs: Int64 = 600_000,
        trajectoryMode: VideoTrajectoryMode = .perRep,
        showLiveChart: Bool = true,
        includeEstimatedPower: Bool = true,
        includeAthleteName: Bool = false,
        lightTheme: Bool = false,
        playbackRate: Double = 1.0
    ) {
        self.showHud = showHud; self.showTrajectory = showTrajectory; self.showLogo = showLogo
        self.colorblindMode = colorblindMode; self.clipRange = clipRange
        self.logoCorner = logoCorner; self.hudCorner = hudCorner
        self.trajectoryWindowUs = trajectoryWindowUs
        self.trajectoryMode = trajectoryMode
        self.showLiveChart = showLiveChart
        self.includeEstimatedPower = includeEstimatedPower
        self.includeAthleteName = includeAthleteName
        self.lightTheme = lightTheme
        self.playbackRate = playbackRate
    }
}

public struct VideoHudRect: Equatable, Sendable {
    public let left: Double
    public let top: Double
    public let right: Double
    public let bottom: Double
    public var width: Double { right - left }
    public var height: Double { bottom - top }
    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
    public func overlaps(_ other: VideoHudRect) -> Bool {
        left < other.right && right > other.left && top < other.bottom && bottom > other.top
    }
}

public struct VideoOverlayLayout: Equatable, Sendable {
    public let logoRect: VideoHudRect?
    public let hudRect: VideoHudRect?
    public init(logoRect: VideoHudRect?, hudRect: VideoHudRect?) {
        self.logoRect = logoRect; self.hudRect = hudRect
    }
}

public enum VideoHudPhaseTone: String, CaseIterable, Codable, Sendable {
    case neutral = "NEUTRAL"
    case active = "ACTIVE"
    case complete = "COMPLETE"
}

/// Snapshot of dynamic HUD state for one source PTS (drives 10B drawing).
public struct VideoHudSnapshot: Equatable, Sendable {
    public let badge: String?
    public let tone: VideoHudPhaseTone
    public let primaryLabel: String
    public let primaryValue: String
    public let liveDetail: String?
    public let activeRepNumber: Int?
    public let totalReps: Int
    /// 0...60 quantized playhead inside the active rep (Kotlin buckets); -1 none.
    public let chartProgressBucket: Int
    /// Instantaneous jump height (m) during flight, parabola model; nil otherwise.
    public let instantaneousHeightM: Double?
    public let instantaneousHeightText: String?
    /// Elapsed flight time (s) during flight; nil otherwise.
    public let flightElapsedS: Double?
    /// Secondary live metrics (e.g., PV, ROM, VL) rendered inside the HUD card.
    public let secondaryMetrics: [VideoHudMetricText]
    /// Optional estimated power line (e.g., "620 W") for encoder exports.
    public let estimatedPowerText: String?

    public init(badge: String?, tone: VideoHudPhaseTone, primaryLabel: String, primaryValue: String,
                liveDetail: String?, activeRepNumber: Int?, totalReps: Int,
                chartProgressBucket: Int = -1, instantaneousHeightM: Double? = nil,
                instantaneousHeightText: String? = nil, flightElapsedS: Double? = nil,
                secondaryMetrics: [VideoHudMetricText] = [],
                estimatedPowerText: String? = nil) {
        self.badge = badge; self.tone = tone; self.primaryLabel = primaryLabel
        self.primaryValue = primaryValue; self.liveDetail = liveDetail
        self.activeRepNumber = activeRepNumber; self.totalReps = totalReps
        self.chartProgressBucket = chartProgressBucket
        self.instantaneousHeightM = instantaneousHeightM; self.flightElapsedS = flightElapsedS
        self.instantaneousHeightText = instantaneousHeightText
        self.secondaryMetrics = secondaryMetrics; self.estimatedPowerText = estimatedPowerText
    }
}

public struct VideoHudMetricText: Equatable, Sendable {
    public let label: String
    public let value: String
    public init(label: String, value: String) { self.label = label; self.value = value }
}

// MARK: - Layout (Kotlin computeVideoOverlayLayout parity)

public enum VideoExportHudLayout {
    public static func compute(
        videoWidth: Int, videoHeight: Int, options: VideoExportOptions,
        hasSecondaryMetrics: Bool = false,
        hasAthleteRow: Bool = false,
        hasRepDots: Bool = false,
        hasLiveChart: Bool = false,
        hasEstimatedPowerRow: Bool = false,
        hasInstantaneousHeight: Bool = false
    ) -> VideoOverlayLayout {
        let w = Double(max(videoWidth, 1))
        let h = Double(max(videoHeight, 1))
        let shortSide = min(w, h)
        let scale = min(max(shortSide / 720.0, 0.55), 3.2)
        let margin = max(26.0 * scale, 12.0)
        let stackGap = max(12.0 * scale, 6.0)

        let logoRect: VideoHudRect?
        if options.showLogo {
            let logoW = min(w - margin * 2, 212.0 * scale)
            let logoH = 52.0 * scale
            logoRect = placeInCorner(w: w, h: h, margin: margin, boxW: logoW, boxH: logoH, corner: options.logoCorner)
        } else {
            logoRect = nil
        }

        let hudRect: VideoHudRect?
        if options.showHud {
            let maxHudW = w >= h ? w * 0.46 : w - margin * 2
            let baseHudW = hasLiveChart ? 412.0 * scale : 380.0 * scale
            let hudW = max(min(maxHudW, baseHudW), min(w - margin * 2, 220.0 * scale))
            var hudH = 122.0 * scale
            if hasInstantaneousHeight { hudH += 20.0 * scale }
            if hasSecondaryMetrics { hudH += 56.0 * scale }
            if hasEstimatedPowerRow { hudH += 54.0 * scale }
            if hasRepDots { hudH += 22.0 * scale }
            if hasLiveChart { hudH += 104.0 * scale }
            if hasAthleteRow { hudH += 24.0 * scale }
            let maxHeightFrac = hasLiveChart ? 0.62 : 0.52
            hudH = min(hudH, h * maxHeightFrac)

            var rect = placeInCorner(w: w, h: h, margin: margin, boxW: hudW, boxH: hudH, corner: options.hudCorner)
            if let logoRect, options.logoCorner == options.hudCorner {
                switch options.hudCorner {
                case .topLeft, .topRight:
                    let shiftedTop = min(logoRect.bottom + stackGap, max(h - margin - hudH, margin))
                    rect = VideoHudRect(left: rect.left, top: shiftedTop, right: rect.right, bottom: shiftedTop + hudH)
                case .bottomLeft, .bottomRight:
                    let shiftedBottom = max(logoRect.top - stackGap, margin + hudH)
                    rect = VideoHudRect(left: rect.left, top: shiftedBottom - hudH, right: rect.right, bottom: shiftedBottom)
                }
            }
            hudRect = rect
        } else {
            hudRect = nil
        }
        return VideoOverlayLayout(logoRect: logoRect, hudRect: hudRect)
    }

    private static func placeInCorner(
        w: Double, h: Double, margin: Double, boxW: Double, boxH: Double, corner: VideoOverlayCorner
    ) -> VideoHudRect {
        let left: Double
        switch corner {
        case .topLeft, .bottomLeft: left = margin
        case .topRight, .bottomRight: left = max(w - margin - boxW, margin)
        }
        let top: Double
        switch corner {
        case .topLeft, .topRight: top = margin
        case .bottomLeft, .bottomRight: top = max(h - margin - boxH, margin)
        }
        return VideoHudRect(left: left, top: top, right: left + boxW, bottom: top + boxH)
    }
}

// MARK: - Jump snapshot

public struct VideoHudJumpSpec: Equatable, Sendable {
    public let takeoffPtsUs: Int64?
    public let landingPtsUs: Int64?
    public let totalHeightM: Double?
    public let heightUnit: ShortLengthUnit
    public let locale: Locale
    public let readyLabel: String
    public let inFlightLabel: String
    public let landedLabel: String
    public let primaryLabel: String
    public let primaryValue: String

    public init(takeoffPtsUs: Int64?, landingPtsUs: Int64?, totalHeightM: Double?,
                readyLabel: String, inFlightLabel: String, landedLabel: String,
                primaryLabel: String, heightUnit: ShortLengthUnit, locale: Locale) {
        self.takeoffPtsUs = takeoffPtsUs; self.landingPtsUs = landingPtsUs
        self.totalHeightM = totalHeightM; self.readyLabel = readyLabel
        self.inFlightLabel = inFlightLabel; self.landedLabel = landedLabel
        self.primaryLabel = primaryLabel
        self.heightUnit = heightUnit
        self.locale = locale
        self.primaryValue = totalHeightM.map { formattedShortLength($0 * 100, unit: heightUnit, locale: locale).combined } ?? "—"
    }
}

public enum VideoHudResolver {
    public static let chartProgressBuckets = 60

    public static func jumpSnapshot(spec: VideoHudJumpSpec, atSourcePtsUs ptsUs: Int64) -> VideoHudSnapshot {
        guard let takeoff = spec.takeoffPtsUs else {
            return VideoHudSnapshot(
                badge: nil, tone: .neutral, primaryLabel: spec.primaryLabel,
                primaryValue: spec.primaryValue, liveDetail: nil,
                activeRepNumber: nil, totalReps: 0)
        }
        if ptsUs < takeoff {
            return VideoHudSnapshot(
                badge: spec.readyLabel, tone: .neutral, primaryLabel: spec.primaryLabel,
                primaryValue: spec.primaryValue, liveDetail: nil,
                activeRepNumber: nil, totalReps: 0)
        }
        if spec.landingPtsUs == nil || ptsUs < spec.landingPtsUs! {
            let elapsedS = Double(max(ptsUs - takeoff, 0)) / 1_000_000.0
            let quantized = (elapsedS * 100.0).rounded() / 100.0
            var height: Double?
            if let total = spec.totalHeightM, let landing = spec.landingPtsUs, landing > takeoff {
                let fraction = Double(ptsUs - takeoff) / Double(landing - takeoff)
                let clamped = min(max(fraction, 0.0), 1.0)
                height = total * 4.0 * clamped * (1.0 - clamped)
            }
            return VideoHudSnapshot(
                badge: spec.inFlightLabel, tone: .active, primaryLabel: spec.primaryLabel,
                primaryValue: spec.primaryValue,
                liveDetail: "\(quantized.formatted(.number.precision(.fractionLength(2)).locale(spec.locale))) s",
                activeRepNumber: nil, totalReps: 0,
                instantaneousHeightM: height,
                instantaneousHeightText: height.map { formattedShortLength($0 * 100, unit: spec.heightUnit, locale: spec.locale).combined },
                flightElapsedS: quantized)
        }
        return VideoHudSnapshot(
            badge: spec.landedLabel, tone: .complete, primaryLabel: spec.primaryLabel,
            primaryValue: spec.primaryValue, liveDetail: nil,
            activeRepNumber: nil, totalReps: 0)
    }

    // MARK: - Encoder snapshot

    public struct RepSegment: Equatable, Sendable {
        public let repNumber: Int
        public let startPtsUs: Int64
        public let endPtsUs: Int64
        public let mcvLabel: String
        public let velocityLossLabel: String?
        public let romLabel: String?
        public let peakVelocityLabel: String?
        public let estimatedPowerLabel: String?

        public init(repNumber: Int, startPtsUs: Int64, endPtsUs: Int64, mcvLabel: String,
                    velocityLossLabel: String? = nil, romLabel: String? = nil,
                    peakVelocityLabel: String? = nil, estimatedPowerLabel: String? = nil) {
            self.repNumber = repNumber; self.startPtsUs = startPtsUs; self.endPtsUs = endPtsUs
            self.mcvLabel = mcvLabel; self.velocityLossLabel = velocityLossLabel; self.romLabel = romLabel
            self.peakVelocityLabel = peakVelocityLabel; self.estimatedPowerLabel = estimatedPowerLabel
        }
    }

    public struct VelocitySample: Equatable, Sendable {
        public let ptsUs: Int64
        public let velocityMps: Double
        public let label: String
        public init(ptsUs: Int64, velocityMps: Double, label: String) {
            self.ptsUs = ptsUs; self.velocityMps = velocityMps; self.label = label
        }
    }

    public static func encoderSnapshot(
        reps: [RepSegment],
        velocitySamples: [VelocitySample],
        totalReps: Int,
        repPrefix: String,
        primaryLabel: String,
        primaryValue: String,
        atSourcePtsUs ptsUs: Int64
    ) -> VideoHudSnapshot {
        let activeRep = reps.last { ptsUs >= $0.startPtsUs && ptsUs <= $0.endPtsUs }
        let lastCompleted = reps.last { ptsUs > $0.endPtsUs }
        let displayRep = activeRep ?? lastCompleted
        let total = max(totalReps, reps.count)

        let liveSample = velocitySamples.last { ptsUs >= $0.ptsUs }
        let badge: String
        if let activeRep {
            badge = "\(repPrefix) \(activeRep.repNumber)/\(total)"
        } else if let lastCompleted {
            badge = "\(repPrefix) \(lastCompleted.repNumber)/\(total)"
        } else {
            badge = "\(repPrefix) 0/\(total)"
        }
        let tone: VideoHudPhaseTone = activeRep != nil ? .active : (lastCompleted != nil ? .complete : .neutral)
        let primaryVal = displayRep?.mcvLabel ?? primaryValue
        let liveDetail: String?
        if activeRep != nil, let liveSample, abs(liveSample.velocityMps) >= 0.05 {
            liveDetail = liveSample.label
        } else {
            liveDetail = displayRep?.velocityLossLabel
        }
        let bucket: Int
        if let activeRep {
            let span = max(activeRep.endPtsUs - activeRep.startPtsUs, 1)
            let fraction = Double(ptsUs - activeRep.startPtsUs) / Double(span)
            bucket = min(max(Int((fraction * Double(chartProgressBuckets)).rounded()), 0), chartProgressBuckets)
        } else if lastCompleted != nil {
            bucket = chartProgressBuckets
        } else {
            bucket = -1
        }
        var secondary: [VideoHudMetricText] = []
        if let rom = displayRep?.romLabel {
            secondary.append(VideoHudMetricText(label: "ROM", value: rom))
        }
        if let pv = displayRep?.peakVelocityLabel {
            secondary.append(VideoHudMetricText(label: "PV", value: pv))
        }
        if let vl = displayRep?.velocityLossLabel {
            secondary.append(VideoHudMetricText(label: "VL", value: vl))
        }
        return VideoHudSnapshot(
            badge: badge, tone: tone, primaryLabel: primaryLabel, primaryValue: primaryVal,
            liveDetail: liveDetail, activeRepNumber: displayRep?.repNumber,
            totalReps: total, chartProgressBucket: bucket,
            secondaryMetrics: secondary,
            estimatedPowerText: displayRep?.estimatedPowerLabel)
    }
}
