import Foundation

/// Pure tracking models (Slice 9A). `GrayscaleFrame` buffers are plain
/// `[UInt8]` luma (no CoreVideo/AVFoundation), so the whole tracker runs
/// deterministically in `swift test` on Ubuntu and in the iOS app.

public struct TrackingInputError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Grayscale frame owned by the caller; row-major luminance with stride.
public struct GrayscaleFrame: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let stride: Int
    public let luma: [UInt8]

    public init(width: Int, height: Int, luma: [UInt8], stride: Int? = nil) throws {
        let resolvedStride = stride ?? width
        guard width > 0, height > 0 else {
            throw TrackingInputError("Frame dimensions must be positive.")
        }
        guard resolvedStride >= width else {
            throw TrackingInputError("Stride must be >= width.")
        }
        guard luma.count == resolvedStride * height else {
            throw TrackingInputError("Expected \(resolvedStride * height) pixels, got \(luma.count).")
        }
        self.width = width; self.height = height; self.stride = resolvedStride; self.luma = luma
    }

    public func pixel(x: Int, y: Int) -> UInt8 {
        luma[y * stride + x]
    }
}

public struct TrackingPoint: Equatable, Codable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) {
        precondition(x.isFinite && y.isFinite, "Point coordinates must be finite.")
        self.x = x; self.y = y
    }
}

/// Rectangular tracking region (Kotlin `ImageRegion`).
public struct TrackingRegion: Equatable, Sendable {
    public let center: TrackingPoint
    public let width: Double
    public let height: Double

    public init(center: TrackingPoint, width: Double, height: Double) throws {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw TrackingInputError("Region dimensions must be finite and positive.")
        }
        self.center = center; self.width = width; self.height = height
    }

    public var left: Double { center.x - width / 2 }
    public var top: Double { center.y - height / 2 }
    public var right: Double { center.x + width / 2 }
    public var bottom: Double { center.y + height / 2 }

    public func contains(_ point: TrackingPoint, margin: Double = 0) -> Bool {
        point.x >= left + margin && point.x <= right - margin
            && point.y >= top + margin && point.y <= bottom - margin
    }

    public func clampedTo(frameWidth: Int, frameHeight: Int) -> TrackingRegion {
        let halfWidth = width / 2
        let halfHeight = height / 2
        let x = min(max(center.x, halfWidth), max(halfWidth, Double(frameWidth - 1) - halfWidth))
        let y = min(max(center.y, halfHeight), max(halfHeight, Double(frameHeight - 1) - halfHeight))
        return try! TrackingRegion(center: TrackingPoint(x: x, y: y), width: width, height: height)
    }
}

public enum TrackingStatus: String, CaseIterable, Sendable {
    case tracked = "TRACKED"
    case uncertain = "UNCERTAIN"
    case lost = "LOST"
    case reanchored = "REANCHORED"
}

public enum ObservationKind: String, CaseIterable, Sendable {
    case klt = "KLT"
    case templateReanchor = "TEMPLATE_REANCHOR"
}

public struct TrackingObservation: Equatable, Sendable {
    public let timestampUs: Int64
    public let point: TrackingPoint?
    public let confidence: Double
    public let status: TrackingStatus
    public let kind: ObservationKind
    /// Optional source frame index. Live-video alignment sets this to the
    /// canonical MP4 frame so persisted encoder samples keep the real frame
    /// mapping instead of being renumbered by sample ordinal.
    public let frameIndex: Int?

    public init(timestampUs: Int64, point: TrackingPoint?, confidence: Double,
                status: TrackingStatus, kind: ObservationKind = .klt,
                frameIndex: Int? = nil) {
        precondition(timestampUs >= 0, "Timestamp must be non-negative.")
        precondition(confidence.isFinite && (0...1).contains(confidence), "Confidence must be in 0..1.")
        precondition(status != .lost || point == nil, "A lost sample cannot claim a position.")
        precondition(status == .lost || point != nil, "A measured sample requires a position.")
        precondition(frameIndex.map { $0 >= 0 } ?? true, "Frame index must be non-negative.")
        self.timestampUs = timestampUs; self.point = point; self.confidence = confidence
        self.status = status; self.kind = kind; self.frameIndex = frameIndex
    }
}

public struct TrackingConfig: Equatable, Sendable {
    public var targetFeatures: Int = 48
    public var minimumFeatures: Int = 8
    public var pyramidLevels: Int = 5
    public var minPyramidDimension: Int = 24
    public var maxPerPixelError: Double = 30.0
    public var windowRadius: Int = 4
    public var maxIterations: Int = 20
    public var convergenceEpsilon: Double = 0.01
    public var forwardBackwardTolerancePx: Double = 1.5
    public var trackingConfidenceThreshold: Double = 0.60
    public var lostConfidenceThreshold: Double = 0.20
    public var maximumUncertainFrames: Int = 5
    public var maximumUncertainDurationUs: Int64 = 250_000
    public var replenishmentRatio: Double = 0.75
    public var featureSpacingPx: Double = 5.0
    public var searchRegionHalfSize: Double = 55.0
    public var templateSearchRadiusPx: Int = 8
    public var templateMinScore: Double = 0.82
    /// Elliptical rim re-anchor cadence in frames (Android default 1 for
    /// offline, 2 for live camera tracking).
    public var reanchorIntervalFrames: Int = 1

    public init() {}
}
