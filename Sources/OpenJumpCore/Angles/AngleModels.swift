import Foundation

/// Typed contract failures for angle model construction. Kotlin expresses
/// these as `require(...)` (IllegalArgumentException); Swift throws this
/// concrete error instead of ever trapping on invalid input. The message
/// strings mirror the Kotlin requirements.
public struct AngleContractError: Error, Equatable, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }

    public init(_ message: String) {
        self.message = message
    }
}

/// A point in original presentation pixels (post-rotation). Dedicated
/// angle-geometry point (not `ImagePoint`): Kotlin's `AnglePoint` allows
/// non-finite coordinates to exist so `AngleGeometry` can report them as
/// a typed invalid measurement instead of failing at construction.
public struct AnglePoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// `false` when any coordinate is NaN or infinite.
    public var isFinite: Bool { x.isFinite && y.isFinite }
}

/// The three manual marks defining an angle; `b` is the vertex.
public struct AngleMarkers: Equatable, Sendable {
    public let a: AnglePoint
    public let b: AnglePoint
    public let c: AnglePoint

    public init(a: AnglePoint, b: AnglePoint, c: AnglePoint) {
        self.a = a
        self.b = b
        self.c = c
    }
}

/// Typed reasons why no measurable angle exists.
public enum AngleInvalidReason: String, Equatable, Sendable {
    /// Some coordinate of A, B or C is not a finite Double.
    case nonFinitePoint = "NON_FINITE_POINT"
    /// A == B or C == B: the vertex coincides with an endpoint.
    case coincidentVertex = "COINCIDENT_VERTEX"
    /// BA/BC vectors are finite but their length overflows Double.
    case vectorOutOfRange = "VECTOR_OUT_OF_RANGE"
}

/// Typed measurement result, so UI can distinguish "not measurable" from a
/// real 0°. Never contains NaN.
public enum AngleMeasurement: Equatable, Sendable {
    /// Interior angle between BA and BC, unrounded, in [0, 180].
    case measured(degrees: Double)
    case invalid(reason: AngleInvalidReason)
}

/// Full video dimensions after applying container rotation for
/// presentation. Minimal pure port of the Android tracking geometry used
/// by the accessible cursor (width/height in presentation pixels).
public struct VideoPresentationGeometry: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) throws {
        guard width > 0 && height > 0 else {
            throw AngleContractError("VideoPresentationGeometry dimensions must be positive.")
        }
        self.width = width
        self.height = height
    }

    public static func fromEncoded(width: Int, height: Int, rotationDegrees: Int) throws -> VideoPresentationGeometry {
        guard width > 0 && height > 0 else {
            throw AngleContractError("VideoPresentationGeometry dimensions must be positive.")
        }
        let normalized = ((rotationDegrees % 360) + 360) % 360
        guard [0, 90, 180, 270].contains(normalized) else {
            throw AngleContractError("Unsupported video rotation: \(rotationDegrees)")
        }
        if normalized == 90 || normalized == 270 {
            return try VideoPresentationGeometry(width: height, height: width)
        }
        return try VideoPresentationGeometry(width: width, height: height)
    }
}
