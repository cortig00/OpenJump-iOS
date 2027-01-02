import Foundation

/// Magnetic snap to the presentation-image borders for manual marks. The
/// threshold scales with the image so small previews and zoomed views feel
/// similar; users can disable it in Angle Studio settings.
public enum AngleEdgeSnap {
    public static let thresholdFraction = 0.035
    public static let minimumThresholdPt = 8.0

    public static func threshold(geometry: VideoPresentationGeometry) -> Double {
        max(Double(min(geometry.width, geometry.height)) * thresholdFraction, minimumThresholdPt)
    }

    public static func snap(
        point: AnglePoint,
        geometry: VideoPresentationGeometry,
        threshold: Double? = nil
    ) -> AnglePoint {
        guard point.isFinite else { return AngleAccessibleCursor.centered(geometry: geometry) }
        let clamped = AngleAccessibleCursor.clamp(geometry: geometry, point: point)
        let t = max(threshold ?? Self.threshold(geometry: geometry), 0)
        let maxX = Double(max(geometry.width - 1, 0))
        let maxY = Double(max(geometry.height - 1, 0))
        var x = clamped.x
        var y = clamped.y
        if x <= t { x = 0 } else if x >= maxX - t { x = maxX }
        if y <= t { y = 0 } else if y >= maxY - t { y = maxY }
        return AnglePoint(x: x, y: y)
    }
}

/// Pure placement helper for the manual reference actions shown after A and B:
/// horizontal/vertical axes, or "Reuse BC" from an already measured angle.
/// The chosen C lies at B along the reference direction, scaled to 30% of the
/// shorter visible image side and kept 10% inside the borders. Port of the
/// Android `referenceEndpoint` over the full image bounds.
public enum AngleReferenceGeometry {
    public static func endpoint(
        a: AnglePoint,
        b: AnglePoint,
        horizontal: Bool,
        reuse: AngleMarkers? = nil,
        geometry: VideoPresentationGeometry
    ) -> AnglePoint? {
        guard a.isFinite, b.isFinite, geometry.width > 0, geometry.height > 0 else { return nil }
        let left = 0.0
        let top = 0.0
        let right = Double(geometry.width - 1)
        let bottom = Double(geometry.height - 1)
        guard b.x >= left, b.x <= right, b.y >= top, b.y <= bottom,
              a != b else { return nil }

        func direction(_ delta: Double, before: Double, after: Double) -> Double {
            if delta < 0 || (delta == 0 && before > after) { return -1 }
            return 1
        }
        let dx: Double
        let dy: Double
        if let reuse {
            dx = reuse.c.x - reuse.b.x
            dy = reuse.c.y - reuse.b.y
        } else if horizontal {
            dx = direction(a.x - b.x, before: b.x - left, after: right - b.x)
            dy = 0
        } else {
            dx = 0
            dy = direction(a.y - b.y, before: b.y - top, after: bottom - b.y)
        }
        let length = hypot(dx, dy)
        guard length.isFinite, length > 0 else { return nil }

        func limit(_ delta: Double, before: Double, after: Double) -> Double {
            if delta > 0 { return after / delta }
            if delta < 0 { return -before / delta }
            return .infinity
        }
        let scale = min(
            0.30 * min(right - left, bottom - top) / length,
            0.90 * limit(dx, before: b.x - left, after: right - b.x),
            0.90 * limit(dy, before: b.y - top, after: bottom - b.y)
        )
        guard scale.isFinite, scale * length >= 1 else { return nil }
        let endpoint = AnglePoint(x: b.x + dx * scale, y: b.y + dy * scale)
        guard endpoint.isFinite else { return nil }
        return AngleAccessibleCursor.clamp(geometry: geometry, point: endpoint)
    }
}

/// Shared comparison arithmetic so editor and saved viewer agree on sign and
/// displayed rounding. Deltas are `baseline − other`, matching the
/// "selected angle − each angle below" definition in the UI.
public enum AngleComparisonMath {
    public static func roundedDisplayDegrees(_ degrees: Double) -> Double? {
        guard degrees.isFinite else { return nil }
        return (degrees * 10).rounded() / 10
    }

    public static func delta(baselineDegrees: Double, otherDegrees: Double) -> Double? {
        guard let baseline = roundedDisplayDegrees(baselineDegrees),
              let other = roundedDisplayDegrees(otherDegrees) else { return nil }
        return ((baseline - other) * 10).rounded() / 10
    }
}
