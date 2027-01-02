import Foundation

/// Pure Swift port of `com.openjump.app.math.JumpMath` (Android/Kotlin) and the
/// narrow `com.openjump.apple.JumpCore` facade (replacing `JumpCoreSpike`).
///
/// Physical model (all input timestamps in microseconds from real PTS):
/// - g = 9.80665 m/s² (standard gravity)
/// - flightTime(s) = (landingUs - takeoffUs) / 1_000_000
/// - height(m) = g * flightTime² / 8
/// - takeoffVelocity(m/s) = g * flightTime / 2
/// - timeToTakeoff(s) = (takeoffUs - movementStartUs) / 1_000_000
/// - RSI-mod = height(m) / timeToTakeoff(s)
public enum JumpMath {
    public static let gravity: Double = 9.80665
    public static let minFlightTimeUs: Int64 = 50_000 // 50 ms

    public struct FlightResults: Equatable, Sendable {
        public let heightM: Double
        public let heightCm: Double
        public let flightTimeS: Double
        public let flightTimeMs: Double
        public let takeoffVelocityMS: Double
    }

    public struct Results: Equatable, Sendable {
        public let heightM: Double
        public let heightCm: Double
        public let flightTimeS: Double
        public let flightTimeMs: Double
        public let takeoffVelocityMS: Double
        public let timeToTakeoffMs: Double
        public let timeToTakeoffS: Double
        public let rsiMod: Double
    }

    public struct InvalidTimes: Error, Equatable, CustomStringConvertible, Sendable {
        public let message: String
        public var description: String { message }

        public init(_ message: String) {
            self.message = message
        }
    }

    public static func usToSeconds(_ us: Int64) -> Double {
        Double(us) / 1_000_000.0
    }

    public static func computeFlight(takeoffUs: Int64?, landingUs: Int64?) throws -> FlightResults {
        guard let takeoffUs, let landingUs else {
            throw InvalidTimes("Missing markers: takeoff and landing are required.")
        }
        guard landingUs > takeoffUs else {
            throw InvalidTimes("Landing must be after takeoff.")
        }
        let (flightTimeUs, overflow) = landingUs.subtractingReportingOverflow(takeoffUs)
        guard !overflow else {
            throw InvalidTimes("Flight time overflow.")
        }
        guard flightTimeUs >= minFlightTimeUs else {
            throw InvalidTimes("Flight time too small (\(flightTimeUs) us). Review markers.")
        }
        let flightTimeS = usToSeconds(flightTimeUs)
        let heightM = gravity * flightTimeS * flightTimeS / 8.0
        return FlightResults(
            heightM: heightM,
            heightCm: heightM * 100.0,
            flightTimeS: flightTimeS,
            flightTimeMs: Double(flightTimeUs) / 1000.0,
            takeoffVelocityMS: gravity * flightTimeS / 2.0
        )
    }

    public static func contactTimeSeconds(contactUs: Int64?, takeoffUs: Int64?) throws -> Double {
        guard let contactUs, let takeoffUs else {
            throw InvalidTimes("Missing markers: initial contact and takeoff are required.")
        }
        guard takeoffUs > contactUs else {
            throw InvalidTimes("Takeoff must be after initial contact.")
        }
        let (contactUsDelta, overflow) = takeoffUs.subtractingReportingOverflow(contactUs)
        guard !overflow else {
            throw InvalidTimes("Contact time overflow.")
        }
        return usToSeconds(contactUsDelta)
    }

    public static func compute(
        movementStartUs: Int64?,
        takeoffUs: Int64?,
        landingUs: Int64?
    ) throws -> Results {
        guard let movementStartUs, let takeoffUs, let landingUs else {
            throw InvalidTimes("Missing markers: movement start, takeoff, and landing are required.")
        }
        guard takeoffUs > movementStartUs else {
            throw InvalidTimes("Takeoff must be after movement start.")
        }
        let flight = try computeFlight(takeoffUs: takeoffUs, landingUs: landingUs)
        let (timeToTakeoffUs, overflow) = takeoffUs.subtractingReportingOverflow(movementStartUs)
        guard !overflow else {
            throw InvalidTimes("Time to takeoff overflow.")
        }
        let timeToTakeoffS = usToSeconds(timeToTakeoffUs)
        guard timeToTakeoffS > 0.0 else {
            throw InvalidTimes("Time to takeoff cannot be zero or negative.")
        }
        let rsiMod = flight.heightM / timeToTakeoffS
        return Results(
            heightM: flight.heightM,
            heightCm: flight.heightCm,
            flightTimeS: flight.flightTimeS,
            flightTimeMs: flight.flightTimeMs,
            takeoffVelocityMS: flight.takeoffVelocityMS,
            timeToTakeoffMs: Double(timeToTakeoffUs) / 1000.0,
            timeToTakeoffS: timeToTakeoffS,
            rsiMod: rsiMod
        )
    }
}

public struct InvalidTemporalJump: Error, Equatable, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }

    public init(_ message: String) {
        self.message = message
    }
}

public struct JumpMetrics: Equatable, Sendable {
    public let heightCm: Double
    public let takeoffVelocityMs: Double
    public let rsiMod: Double
    public let flightTimeMs: Double

    public init(heightCm: Double, takeoffVelocityMs: Double, rsiMod: Double, flightTimeMs: Double) {
        self.heightCm = heightCm
        self.takeoffVelocityMs = takeoffVelocityMs
        self.rsiMod = rsiMod
        self.flightTimeMs = flightTimeMs
    }
}

public struct TemporalJumpMetrics: Equatable, Sendable {
    public let hasHeightCm: Bool
    public let heightCm: Double
    public let hasFlightTimeMs: Bool
    public let flightTimeMs: Double
    public let hasTakeoffVelocityMps: Bool
    public let takeoffVelocityMps: Double
    public let hasTimeToTakeoffMs: Bool
    public let timeToTakeoffMs: Double
    public let hasRsiMod: Bool
    public let rsiMod: Double
    public let hasContactTimeMs: Bool
    public let contactTimeMs: Double
    public let hasRsi: Bool
    public let rsi: Double
}

public struct JumpCore: Sendable {
    public init() {}

    public func calculate(startUs: Int64, takeoffUs: Int64, landingUs: Int64) throws -> JumpMetrics {
        let result = try JumpMath.compute(movementStartUs: startUs, takeoffUs: takeoffUs, landingUs: landingUs)
        return JumpMetrics(
            heightCm: result.heightCm,
            takeoffVelocityMs: result.takeoffVelocityMS,
            rsiMod: result.rsiMod,
            flightTimeMs: result.flightTimeMs
        )
    }

    public func calculateTemporal(
        protocolKey: String,
        firstEventUs: Int64,
        takeoffUs: Int64,
        landingUs: Int64
    ) throws -> TemporalJumpMetrics {
        if takeoffUs < 0 || landingUs < 0 || (protocolKey != "SJ" && firstEventUs < 0) {
            throw InvalidTemporalJump("Temporal jump timestamps must be nonnegative.")
        }
        do {
            switch protocolKey {
            case "CMJ", "ABALAKOV", "UNILATERAL":
                let result = try JumpMath.compute(
                    movementStartUs: firstEventUs,
                    takeoffUs: takeoffUs,
                    landingUs: landingUs
                )
                return try makeTemporalMetrics(
                    heightCm: result.heightCm,
                    flightTimeMs: result.flightTimeMs,
                    takeoffVelocityMps: result.takeoffVelocityMS,
                    timeToTakeoffMs: result.timeToTakeoffMs,
                    rsiMod: result.rsiMod
                )
            case "SJ":
                let result = try JumpMath.computeFlight(takeoffUs: takeoffUs, landingUs: landingUs)
                return try makeTemporalMetrics(
                    heightCm: result.heightCm,
                    flightTimeMs: result.flightTimeMs,
                    takeoffVelocityMps: result.takeoffVelocityMS
                )
            case "DROP_JUMP":
                let flight = try JumpMath.computeFlight(takeoffUs: takeoffUs, landingUs: landingUs)
                let contactSeconds = try JumpMath.contactTimeSeconds(contactUs: firstEventUs, takeoffUs: takeoffUs)
                return try makeTemporalMetrics(
                    heightCm: flight.heightCm,
                    flightTimeMs: flight.flightTimeMs,
                    takeoffVelocityMps: flight.takeoffVelocityMS,
                    contactTimeMs: contactSeconds * 1_000.0,
                    rsi: flight.heightM / contactSeconds
                )
            default:
                throw InvalidTemporalJump("Unsupported temporal protocol: \(protocolKey)")
            }
        } catch let error as JumpMath.InvalidTimes {
            throw InvalidTemporalJump(error.message)
        }
    }

    private func makeTemporalMetrics(
        heightCm: Double = 0.0,
        flightTimeMs: Double = 0.0,
        takeoffVelocityMps: Double = 0.0,
        timeToTakeoffMs: Double = 0.0,
        rsiMod: Double = 0.0,
        contactTimeMs: Double = 0.0,
        rsi: Double = 0.0
    ) throws -> TemporalJumpMetrics {
        let values = [heightCm, flightTimeMs, takeoffVelocityMps, timeToTakeoffMs, rsiMod, contactTimeMs, rsi]
        if values.contains(where: { !$0.isFinite }) {
            throw InvalidTemporalJump("Temporal jump metrics are not finite.")
        }
        return TemporalJumpMetrics(
            hasHeightCm: heightCm != 0.0,
            heightCm: heightCm,
            hasFlightTimeMs: flightTimeMs != 0.0,
            flightTimeMs: flightTimeMs,
            hasTakeoffVelocityMps: takeoffVelocityMps != 0.0,
            takeoffVelocityMps: takeoffVelocityMps,
            hasTimeToTakeoffMs: timeToTakeoffMs != 0.0,
            timeToTakeoffMs: timeToTakeoffMs,
            hasRsiMod: rsiMod != 0.0,
            rsiMod: rsiMod,
            hasContactTimeMs: contactTimeMs != 0.0,
            contactTimeMs: contactTimeMs,
            hasRsi: rsi != 0.0,
            rsi: rsi
        )
    }
}
