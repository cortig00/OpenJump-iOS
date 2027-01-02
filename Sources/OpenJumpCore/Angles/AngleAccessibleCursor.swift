import Foundation

/// Accessible cursor for the A/B/C points of the angle editor: the
/// no-touch alternative to dragging (discrete steps + explicit confirm).
/// Works in the same presentation-pixel space as gestures. The step is
/// 2% of the smaller image side with a pixel floor; limits are the last
/// valid pixel (`size - 1`). Non-finite input falls back to the image
/// center, so results are always finite. Faithful port of the Android
/// `AngleAccessibleCursor` (internal there; public here for the pure
/// core and its tests).
public enum AngleAccessibleCursor {
    public static let stepFraction = 0.02
    public static let minStep = 4.0

    public static func step(geometry: VideoPresentationGeometry) -> Double {
        max(Double(min(geometry.width, geometry.height)) * stepFraction, minStep)
    }

    public static func centered(geometry: VideoPresentationGeometry) -> AnglePoint {
        AnglePoint(x: Double(geometry.width) / 2.0, y: Double(geometry.height) / 2.0)
    }

    public static func clamp(geometry: VideoPresentationGeometry, point: AnglePoint) -> AnglePoint {
        guard point.isFinite else { return centered(geometry: geometry) }
        return AnglePoint(
            x: min(max(point.x, 0.0), lastPixel(geometry.width)),
            y: min(max(point.y, 0.0), lastPixel(geometry.height))
        )
    }

    public static func moved(
        geometry: VideoPresentationGeometry,
        from: AnglePoint,
        dx: Double,
        dy: Double
    ) -> AnglePoint {
        clamp(geometry: geometry, point: AnglePoint(x: from.x + dx, y: from.y + dy))
    }

    private static func lastPixel(_ size: Int) -> Double {
        Double(max(size - 1, 0))
    }
}
