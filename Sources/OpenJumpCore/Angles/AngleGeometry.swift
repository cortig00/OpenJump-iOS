import Foundation

/// Pure geometric core of the manual 2D angle tool: interior angle at
/// vertex B between sides BA and BC, in original presentation pixels.
/// `atan2(|cross|, dot)` on unit vectors is stable near 0°/180° where
/// `acos(dot)` loses precision; the result is unrounded in [0, 180] and
/// never NaN. Faithful port of the Android `AngleGeometry`.
public enum AngleGeometry {
    public static func measure(markers: AngleMarkers) -> AngleMeasurement {
        measure(a: markers.a, b: markers.b, c: markers.c)
    }

    public static func measure(a: AnglePoint, b: AnglePoint, c: AnglePoint) -> AngleMeasurement {
        guard a.isFinite, b.isFinite, c.isFinite else {
            return .invalid(reason: .nonFinitePoint)
        }
        guard a != b, c != b else {
            return .invalid(reason: .coincidentVertex)
        }

        let bax = a.x - b.x
        let bay = a.y - b.y
        let bcx = c.x - b.x
        let bcy = c.y - b.y
        guard bax.isFinite, bay.isFinite, bcx.isFinite, bcy.isFinite else {
            return .invalid(reason: .vectorOutOfRange)
        }

        let lenBa = hypot(bax, bay)
        let lenBc = hypot(bcx, bcy)
        guard lenBa.isFinite, lenBc.isFinite else {
            return .invalid(reason: .vectorOutOfRange)
        }
        guard lenBa != 0.0, lenBc != 0.0 else {
            // Catches coincidences `==` misses, e.g. A = (-0.0, -0.0), B = (0.0, 0.0).
            return .invalid(reason: .coincidentVertex)
        }

        let ux = bax / lenBa
        let uy = bay / lenBa
        let vx = bcx / lenBc
        let vy = bcy / lenBc

        let dot = ux * vx + uy * vy
        let cross = ux * vy - uy * vx
        let radians = atan2(abs(cross), dot)

        return .measured(degrees: radians * 180.0 / Double.pi)
    }
}
