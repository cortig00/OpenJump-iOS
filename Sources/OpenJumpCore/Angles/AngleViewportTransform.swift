import Foundation

/// Bidirectional pure mapping between presentation-image pixels
/// (`0..<width`, `0..<height`) and SwiftUI canvas coordinates for the
/// interactive angles canvas. The base mapping is aspect-fit centered;
/// zoom (1...6) scales about the fitted center and pan offsets it.
/// Non-finite inputs and degenerate rects are rejected with `nil` from
/// `canvasToImage` instead of trapping.
public struct AngleViewportTransform: Equatable, Sendable {
    public let geometry: VideoPresentationGeometry
    public let canvasWidth: Double
    public let canvasHeight: Double
    public let zoom: Double
    public let panX: Double
    public let panY: Double

    public init(
        geometry: VideoPresentationGeometry,
        canvasWidth: Double,
        canvasHeight: Double,
        zoom: Double = 1.0,
        panX: Double = 0.0,
        panY: Double = 0.0
    ) {
        self.geometry = geometry
        self.canvasWidth = canvasWidth.isFinite && canvasWidth > 0 ? canvasWidth : 0
        self.canvasHeight = canvasHeight.isFinite && canvasHeight > 0 ? canvasHeight : 0
        self.zoom = Self.clampedZoom(zoom)
        let base = Self.fittedRect(image: geometry, canvasWidth: self.canvasWidth, canvasHeight: self.canvasHeight)
        let clamped = Self.clampedPan(panX: panX, panY: panY, fitted: base, zoom: self.zoom)
        self.panX = clamped.x
        self.panY = clamped.y
    }

    /// Aspect-fit rect of `image` centered in the canvas (zoom 1, no pan).
    public static func fittedRect(
        image: VideoPresentationGeometry,
        canvasWidth: Double,
        canvasHeight: Double
    ) -> (x: Double, y: Double, width: Double, height: Double) {
        guard canvasWidth.isFinite, canvasHeight.isFinite,
              canvasWidth > 0, canvasHeight > 0,
              image.width > 0, image.height > 0 else {
            return (0, 0, 0, 0)
        }
        let scale = min(canvasWidth / Double(image.width), canvasHeight / Double(image.height))
        let width = Double(image.width) * scale
        let height = Double(image.height) * scale
        return (
            x: (canvasWidth - width) / 2,
            y: (canvasHeight - height) / 2,
            width: width,
            height: height
        )
    }

    /// The fitted rect before zoom/pan for this transform.
    public var fittedRect: (x: Double, y: Double, width: Double, height: Double) {
        Self.fittedRect(image: geometry, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
    }

    /// Rect actually displayed (fitted rect zoomed about its center, then panned).
    public var displayedRect: (x: Double, y: Double, width: Double, height: Double) {
        let base = fittedRect
        let zoomedWidth = base.width * zoom
        let zoomedHeight = base.height * zoom
        let centerX = base.x + base.width / 2 + panX
        let centerY = base.y + base.height / 2 + panY
        return (
            x: centerX - zoomedWidth / 2,
            y: centerY - zoomedHeight / 2,
            width: zoomedWidth,
            height: zoomedHeight
        )
    }

    public func imageToCanvas(_ point: AnglePoint) -> AnglePoint {
        let rect = displayedRect
        guard geometry.width > 0, geometry.height > 0, rect.width > 0, rect.height > 0 else {
            return AnglePoint(x: 0, y: 0)
        }
        return AnglePoint(
            x: rect.x + (point.x / Double(geometry.width)) * rect.width,
            y: rect.y + (point.y / Double(geometry.height)) * rect.height
        )
    }

    /// Inverse mapping. Returns nil for degenerate rects or non-finite
    /// input. With `clampToImage` (default) the result is clamped to the
    /// last valid pixel via `AngleAccessibleCursor.clamp`.
    public func canvasToImage(_ point: AnglePoint, clampToImage: Bool = true) -> AnglePoint? {
        guard point.isFinite, geometry.width > 0, geometry.height > 0 else { return nil }
        let rect = displayedRect
        guard rect.width > 0, rect.height > 0, rect.width.isFinite, rect.height.isFinite else {
            return nil
        }
        let imagePoint = AnglePoint(
            x: ((point.x - rect.x) / rect.width) * Double(geometry.width),
            y: ((point.y - rect.y) / rect.height) * Double(geometry.height)
        )
        guard imagePoint.isFinite else { return nil }
        if clampToImage {
            return AngleAccessibleCursor.clamp(geometry: geometry, point: imagePoint)
        }
        return imagePoint
    }

    /// Nearest visible marker within `radiusPt` canvas points; ties
    /// resolve to the last drawn angle (reverse order), then A→B→C.
    public func hitTest(
        markers angles: [Angle],
        atCanvasPoint point: AnglePoint,
        radiusPt: Double = 28.0,
        includeHidden: Bool = false
    ) -> (angleId: AngleId, marker: AngleMarker)? {
        guard point.isFinite, radiusPt.isFinite, radiusPt >= 0 else { return nil }
        var best: (distance: Double, angleId: AngleId, marker: AngleMarker)?
        for angle in angles.reversed() {
            guard includeHidden || angle.visible else { continue }
            let candidates: [(AngleMarker, AnglePoint)] = [
                (.a, angle.markers.a), (.b, angle.markers.b), (.c, angle.markers.c),
            ]
            for (marker, imagePoint) in candidates {
                let canvasPoint = imageToCanvas(imagePoint)
                let distance = hypot(canvasPoint.x - point.x, canvasPoint.y - point.y)
                guard distance <= radiusPt, distance.isFinite else { continue }
                if best == nil || distance < best!.distance {
                    best = (distance, angle.id, marker)
                }
            }
        }
        guard let best else { return nil }
        return (best.angleId, best.marker)
    }

    public static func clampedZoom(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(6.0, max(1.0, value))
    }

    /// Clamps pan so the zoomed image center can move at most half the
    /// zoomed fitted size per axis (the image never leaves the canvas
    /// entirely on that axis). Non-finite components become 0.
    public static func clampedPan(
        panX: Double,
        panY: Double,
        fitted: (x: Double, y: Double, width: Double, height: Double),
        zoom: Double
    ) -> (x: Double, y: Double) {
        let limitX = fitted.width * clampedZoom(zoom) / 2
        let limitY = fitted.height * clampedZoom(zoom) / 2
        let clampedX = panX.isFinite ? min(max(panX, -limitX), limitX) : 0
        let clampedY = panY.isFinite ? min(max(panY, -limitY), limitY) : 0
        return (clampedX, clampedY)
    }

    /// Computes the clamped `(zoom, panX, panY)` that keeps the image point
    /// under `startFocal` locked under `currentFocal` while pinching from
    /// `startZoom` to `proposedZoom`.
    public static func anchoredPinch(
        startZoom: Double,
        proposedZoom: Double,
        startPanX: Double,
        startPanY: Double,
        startFocalX: Double,
        startFocalY: Double,
        currentFocalX: Double,
        currentFocalY: Double,
        fitted: (x: Double, y: Double, width: Double, height: Double),
        maxZoom: Double = 6.0
    ) -> (zoom: Double, panX: Double, panY: Double) {
        let safeMax = maxZoom.isFinite && maxZoom > 1.0 ? maxZoom : 6.0
        let z0 = min(max(startZoom.isFinite ? startZoom : 1.0, 1.0), safeMax)
        let z1 = min(max(proposedZoom.isFinite ? proposedZoom : 1.0, 1.0), safeMax)
        if z1 <= 1.01 {
            return (1.0, 0.0, 0.0)
        }
        let centerX = fitted.x + fitted.width / 2
        let centerY = fitted.y + fitted.height / 2
        let safeStartPanX = startPanX.isFinite ? startPanX : 0
        let safeStartPanY = startPanY.isFinite ? startPanY : 0
        let sx = startFocalX.isFinite ? startFocalX : centerX
        let sy = startFocalY.isFinite ? startFocalY : centerY
        let cx = currentFocalX.isFinite ? currentFocalX : centerX
        let cy = currentFocalY.isFinite ? currentFocalY : centerY
        let dx = sx - (centerX + safeStartPanX)
        let dy = sy - (centerY + safeStartPanY)
        let ratio = z1 / z0
        let rawPanX = cx - centerX - dx * ratio
        let rawPanY = cy - centerY - dy * ratio
        let clamped = clampedPan(panX: rawPanX, panY: rawPanY, fitted: fitted, zoom: z1)
        return (z1, clamped.x, clamped.y)
    }
}

/// Clinical goniometry presets linking a reading formula with an
/// optional automatic reference axis (Slice 3D engines).
public enum AngleClinicalPreset: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case direct
    case kneeFlexion
    case kneeExtensionSigned
    case modifiedThomasSigned
    case hipFlexion
    case shoulderFlexion
    case shoulderAbduction
    case elbowFlexion
    case elbowExtension
    case hipAbduction
    case elyTest
    case anklePlantarflexion
    case ankleDorsiflexion

    public var id: String { rawValue }

    public var formula: AngleReadingFormula {
        switch self {
        case .direct, .shoulderFlexion, .shoulderAbduction:
            return .direct
        case .kneeFlexion, .hipFlexion, .elbowFlexion, .elbowExtension, .elyTest:
            return .supplementary180
        case .kneeExtensionSigned:
            return .kneeExtensionSigned
        case .modifiedThomasSigned:
            return .modifiedThomasSigned
        case .anklePlantarflexion, .hipAbduction:
            return .excessOver90
        case .ankleDorsiflexion:
            return .deficitBelow90
        }
    }

    public var autoAxis: AngleAutoAxis {
        switch self {
        case .modifiedThomasSigned, .hipFlexion:
            return .horizontalTowardC
        case .shoulderFlexion, .shoulderAbduction:
            return .verticalDown
        case .direct, .kneeFlexion, .kneeExtensionSigned, .anklePlantarflexion, .ankleDorsiflexion,
             .elbowFlexion, .elbowExtension, .hipAbduction, .elyTest:
            return .none
        }
    }

    /// Localization key (`angles.preset.<rawValue>`) in the 14 locales.
    public var titleKey: String {
        "angles.preset.\(rawValue)"
    }
}
