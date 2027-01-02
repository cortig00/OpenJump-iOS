import Foundation

/// Clinical formula converting interior angle ∠ABC ∈ [0°, 180°] to the
/// protocol reading value. Faithful port of Android `AngleReadingFormula`.
public enum AngleReadingFormula: String, Codable, Equatable, Sendable {
    case direct = "DIRECT"
    case supplementary180 = "SUPPLEMENTARY_180"
    case excessOver90 = "EXCESS_OVER_90"
    case excessOver90FromC = "EXCESS_OVER_90_FROM_C"
    case deficitBelow90 = "DEFICIT_BELOW_90"
    case kneeExtensionSigned = "KNEE_EXTENSION_SIGNED"
    case modifiedThomasSigned = "MODIFIED_THOMAS_SIGNED"
}

/// Clinical qualifier of a reading relative to the neutral posture.
public enum AngleClinicalQualifier: String, Equatable, Sendable {
    case none = "NONE"
    case hyperextension = "HYPEREXTENSION"
    case aboveHorizontal = "ABOVE_HORIZONTAL"
    case belowHorizontal = "BELOW_HORIZONTAL"
}

/// Clinical reading derived from a measured interior angle.
public struct AngleClinicalReading: Equatable, Sendable {
    public let rawInteriorDegrees: Double
    public let displayDegrees: Double
    public let mobilityValue: Double
    public let qualifier: AngleClinicalQualifier

    public init(
        rawInteriorDegrees: Double,
        displayDegrees: Double,
        mobilityValue: Double,
        qualifier: AngleClinicalQualifier = .none
    ) {
        self.rawInteriorDegrees = rawInteriorDegrees
        self.displayDegrees = displayDegrees
        self.mobilityValue = mobilityValue
        self.qualifier = qualifier
    }
}

/// Automatic gravity/plinth reference axis for placing point A aligned
/// with vertex B.
public enum AngleAutoAxis: String, Codable, Equatable, Sendable {
    case none = "NONE"
    case verticalDown = "VERTICAL_DOWN"
    case verticalUp = "VERTICAL_UP"
    case horizontalTowardC = "HORIZONTAL_TOWARD_C"
}

/// Pure clinical computation over presentation-pixel coordinates
/// (+x right, +y down). Faithful port of Android `AngleClinicalMath`.
public enum AngleClinicalMath {
    private static let zeroSnapEpsilonDeg = 0.05
    private static let collinearEpsilon = 1e-6
    private static let minArmLengthPx = 24.0
    private static let preferredMinArmPx = 36.0

    public static func evaluate(
        markers: AngleMarkers,
        rawInteriorDegrees: Double,
        formula: AngleReadingFormula
    ) -> AngleClinicalReading {
        guard rawInteriorDegrees.isFinite else {
            return AngleClinicalReading(
                rawInteriorDegrees: rawInteriorDegrees, displayDegrees: 0.0, mobilityValue: 0.0
            )
        }
        let raw = min(180.0, max(0.0, rawInteriorDegrees))
        switch formula {
        case .direct:
            return AngleClinicalReading(
                rawInteriorDegrees: raw, displayDegrees: raw, mobilityValue: raw
            )
        case .supplementary180:
            let clinical = min(180.0, max(0.0, 180.0 - raw))
            return AngleClinicalReading(
                rawInteriorDegrees: raw, displayDegrees: clinical, mobilityValue: clinical
            )
        case .excessOver90, .excessOver90FromC:
            let clinical = min(90.0, max(0.0, raw - 90.0))
            return AngleClinicalReading(
                rawInteriorDegrees: raw, displayDegrees: clinical, mobilityValue: clinical
            )
        case .deficitBelow90:
            let clinical = min(90.0, max(0.0, 90.0 - raw))
            return AngleClinicalReading(
                rawInteriorDegrees: raw, displayDegrees: clinical, mobilityValue: clinical
            )
        case .kneeExtensionSigned:
            return evaluateKneeExtension(markers: markers, rawInteriorDegrees: raw)
        case .modifiedThomasSigned:
            return evaluateModifiedThomas(markers: markers, rawInteriorDegrees: raw)
        }
    }

    public static func evaluate(
        angle: Angle,
        formula: AngleReadingFormula
    ) -> AngleClinicalReading? {
        guard case .measured(let degrees) = angle.measurement else { return nil }
        return evaluate(markers: angle.markers, rawInteriorDegrees: degrees, formula: formula)
    }

    private static func evaluateKneeExtension(
        markers: AngleMarkers,
        rawInteriorDegrees: Double
    ) -> AngleClinicalReading {
        let deficit = min(180.0, max(0.0, 180.0 - rawInteriorDegrees))
        guard deficit > zeroSnapEpsilonDeg else {
            return AngleClinicalReading(
                rawInteriorDegrees: rawInteriorDegrees, displayDegrees: 0.0, mobilityValue: 0.0
            )
        }
        let a = markers.a
        let b = markers.b
        let c = markers.c
        let dxAC = c.x - a.x
        let dyAC = c.y - a.y
        var isHyperextended = false
        if abs(dxAC) > abs(dyAC), abs(dxAC) > collinearEpsilon {
            let t = (b.x - a.x) / dxAC
            if (0.0...1.0).contains(t) {
                let lineY = a.y + t * dyAC
                isHyperextended = b.y > lineY + collinearEpsilon
            }
        }
        if isHyperextended {
            return AngleClinicalReading(
                rawInteriorDegrees: rawInteriorDegrees,
                displayDegrees: -deficit,
                mobilityValue: 0.0,
                qualifier: .hyperextension
            )
        }
        return AngleClinicalReading(
            rawInteriorDegrees: rawInteriorDegrees,
            displayDegrees: deficit,
            mobilityValue: deficit
        )
    }

    private static func evaluateModifiedThomas(
        markers: AngleMarkers,
        rawInteriorDegrees: Double
    ) -> AngleClinicalReading {
        let a = markers.a
        let b = markers.b
        let c = markers.c
        let dxAB = a.x - b.x
        let dyAB = a.y - b.y
        let dxCB = c.x - b.x
        let dyCB = c.y - b.y
        let lenAB = hypot(dxAB, dyAB)
        let lenCB = hypot(dxCB, dyCB)
        guard lenAB > collinearEpsilon, lenCB > collinearEpsilon else {
            return AngleClinicalReading(
                rawInteriorDegrees: rawInteriorDegrees,
                displayDegrees: rawInteriorDegrees,
                mobilityValue: rawInteriorDegrees
            )
        }
        // If A ended up opposite C horizontally, reflect the ray toward the
        // feet so the acute plinth angle is always measured on the thigh side.
        let sameHorizontalSide = dxAB * dxCB >= 0.0
        let rx = sameHorizontalSide ? dxAB : -dxAB
        let ry = sameHorizontalSide ? dyAB : -dyAB
        let orientedMeasure = AngleGeometry.measure(
            a: AnglePoint(x: b.x + rx, y: b.y + ry), b: b, c: c
        )
        let mag: Double
        if case .measured(let degrees) = orientedMeasure {
            mag = min(180.0, max(0.0, degrees))
        } else {
            mag = min(180.0, max(0.0, rawInteriorDegrees))
        }
        guard mag > zeroSnapEpsilonDeg else {
            return AngleClinicalReading(
                rawInteriorDegrees: rawInteriorDegrees, displayDegrees: 0.0, mobilityValue: 0.0
            )
        }
        let ux = rx / lenAB
        let uy = ry / lenAB
        let vx = dxCB / lenCB
        let vy = dyCB / lenCB
        let cross = ux * vy - uy * vx
        let isBelowHorizontal: Bool
        if ux > collinearEpsilon {
            isBelowHorizontal = cross > collinearEpsilon
        } else if ux < -collinearEpsilon {
            isBelowHorizontal = cross < -collinearEpsilon
        } else {
            isBelowHorizontal = c.y > b.y + collinearEpsilon
        }
        if isBelowHorizontal {
            return AngleClinicalReading(
                rawInteriorDegrees: rawInteriorDegrees,
                displayDegrees: -mag,
                mobilityValue: 0.0,
                qualifier: .belowHorizontal
            )
        }
        return AngleClinicalReading(
            rawInteriorDegrees: rawInteriorDegrees,
            displayDegrees: mag,
            mobilityValue: mag,
            qualifier: .aboveHorizontal
        )
    }

    /// Reference point A on the automatic axis from vertex B (and optional
    /// distal point C), always satisfying A != B even near image borders.
    public static func computeAutoAxisPoint(
        axis: AngleAutoAxis,
        vertexB: AnglePoint,
        referenceC: AnglePoint?,
        imageWidth: Double,
        imageHeight: Double
    ) -> AnglePoint? {
        guard axis != .none, vertexB.isFinite else { return nil }
        let safeW = max(imageWidth, 100.0)
        let safeH = max(imageHeight, 100.0)
        let maxX = max(imageWidth - 1.0, 0.0)
        let maxY = max(imageHeight - 1.0, 0.0)
        let cDistance = referenceC.flatMap { candidate -> Double? in
            guard candidate.isFinite else { return nil }
            return hypot(candidate.x - vertexB.x, candidate.y - vertexB.y)
        }
        let armLength = max(cDistance ?? (min(safeW, safeH) * 0.22), preferredMinArmPx)

        switch axis {
        case .none:
            return nil
        case .verticalDown:
            let available = maxY - vertexB.y
            guard available >= minArmLengthPx else { return nil }
            return AnglePoint(x: vertexB.x, y: min(vertexB.y + armLength, maxY))
        case .verticalUp:
            let available = vertexB.y
            guard available >= minArmLengthPx else { return nil }
            return AnglePoint(x: vertexB.x, y: max(vertexB.y - armLength, 0.0))
        case .horizontalTowardC:
            let dir: Double
            if let referenceC, referenceC.isFinite, abs(referenceC.x - vertexB.x) > 1e-3 {
                dir = referenceC.x >= vertexB.x ? 1.0 : -1.0
            } else {
                dir = vertexB.x < safeW * 0.5 ? 1.0 : -1.0
            }
            let available = dir > 0 ? maxX - vertexB.x : vertexB.x
            guard available >= minArmLengthPx else { return nil }
            return AnglePoint(
                x: min(max(vertexB.x + dir * armLength, 0.0), maxX),
                y: vertexB.y
            )
        }
    }

    /// Whether segment B→A is aligned with the automatic axis within
    /// `toleranceDegrees`.
    public static func isAlignedWithAutoAxis(
        pointA: AnglePoint,
        vertexB: AnglePoint,
        axis: AngleAutoAxis,
        toleranceDegrees: Double = 1.5
    ) -> Bool {
        guard axis != .none, pointA.isFinite, vertexB.isFinite else { return false }
        let dx = pointA.x - vertexB.x
        let dy = pointA.y - vertexB.y
        let length = hypot(dx, dy)
        guard length > collinearEpsilon else { return false }
        let ux = dx / length
        let uy = dy / length
        let dot: Double
        switch axis {
        case .none:
            return false
        case .verticalDown:
            dot = uy
        case .verticalUp:
            dot = -uy
        case .horizontalTowardC:
            dot = abs(ux)
        }
        let clamped = min(1.0, max(-1.0, dot))
        return acos(clamped) * 180.0 / Double.pi <= toleranceDegrees
    }
}
