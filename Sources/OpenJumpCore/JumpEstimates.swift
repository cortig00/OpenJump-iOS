import Foundation

/// Immutable profile values captured when an athlete is assigned to a
/// measurement. Pure Swift port of `AthleteAnthropometrics` in the Android
/// `ProtocolModels.kt` (which rejects non-finite / non-positive values at
/// construction): the Swift memberwise initializer simply stores the values
/// and `JumpEstimates` omits every estimate whose inputs are not finite and
/// positive, so an invalid snapshot can never produce a metric.
public struct AthleteAnthropometrics: Equatable, Sendable {
    public let weightKg: Double?
    public let heightCm: Double?

    public init(weightKg: Double? = nil, heightCm: Double? = nil) {
        self.weightKg = weightKg
        self.heightCm = heightCm
    }

    public init(athlete: Athlete) {
        self.weightKg = athlete.weightKg
        self.heightCm = athlete.heightCm
    }
}

/// Athlete-dependent estimates appended to an otherwise athlete-independent
/// protocol result. Pure Swift port of
/// `com.openjump.app.math.JumpEstimates` (Android/Kotlin): identical formulas,
/// keys and units. This type is standalone — it never alters
/// `TemporalJumpEngine.calculate(draft:)`; integration with persistence/UI is
/// a later slice.
public enum JumpEstimates {

    /// Keys produced by this calculator (the Kotlin `MetricKey.isEstimate`
    /// set). `enrich` strips them from the base metrics before appending, so
    /// enriching an already-enriched result never duplicates estimates.
    private static let estimateKeys: Set<String> = [
        "ESTIMATED_PEAK_POWER_SAYERS_W",
        "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG",
        "ESTIMATED_POTENTIAL_ENERGY_J",
        "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J",
        "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS",
        "RELATIVE_JUMP_HEIGHT_PERCENT",
        "RELATIVE_HORIZONTAL_DISTANCE_PERCENT",
    ]

    /// Standalone calculation: returns only the estimates, with ordinals
    /// assigned sequentially starting at 0.
    public static func calculate(
        protocolKey: SavedProtocol,
        metrics: [SavedMetric],
        athlete: AthleteAnthropometrics
    ) -> [SavedMetric] {
        makeMetrics(protocolKey: protocolKey, metrics: metrics, athlete: athlete, startingOrdinal: 0)
    }

    /// Appends the estimates to `metrics` (with any previous estimates
    /// removed, mirroring Kotlin `enrich`). Estimate ordinals continue
    /// sequentially after the maximum existing ordinal of the base metrics
    /// (or from 0 when there are no base metrics).
    public static func enrich(
        protocolKey: SavedProtocol,
        metrics: [SavedMetric],
        athlete: AthleteAnthropometrics
    ) -> [SavedMetric] {
        let baseMetrics = metrics.filter { !estimateKeys.contains($0.key) }
        let startingOrdinal = (baseMetrics.map(\.ordinal).max() ?? -1) + 1
        let estimates = makeMetrics(
            protocolKey: protocolKey,
            metrics: baseMetrics,
            athlete: athlete,
            startingOrdinal: startingOrdinal
        )
        return baseMetrics + estimates
    }

    private static func makeMetrics(
        protocolKey: SavedProtocol,
        metrics: [SavedMetric],
        athlete: AthleteAnthropometrics,
        startingOrdinal: Int
    ) -> [SavedMetric] {
        // `firstValue` mirrors Kotlin: the first metric with the key wins and
        // is then required to be strictly positive; later duplicates are
        // never consulted.
        let jumpHeightCm = firstPositiveValue(in: metrics, key: "HEIGHT_CM")
        let jumpHeightM = jumpHeightCm.map { $0 / 100.0 }
        let distanceM = firstPositiveValue(in: metrics, key: "DISTANCE_M")
            ?? firstPositiveValue(in: metrics, key: "DISTANCE_CM").map { $0 / 100.0 }
        let massKg = athlete.weightKg.flatMap { $0.isFinite && $0 > 0.0 ? $0 : nil }
        let statureCm = athlete.heightCm.flatMap { $0.isFinite && $0 > 0.0 ? $0 : nil }

        var values: [(key: String, unit: String, value: Double)] = []

        // 1. Sayers peak power — only SJ/CMJ, only when the power is usable.
        if let massKg, let jumpHeightCm,
           protocolKey == .sj || protocolKey == .cmj {
            let powerW = 60.7 * jumpHeightCm + 45.3 * massKg - 2055.0
            if powerW.isFinite && powerW > 0.0 {
                values.append(("ESTIMATED_PEAK_POWER_SAYERS_W", "WATT", powerW))
                values.append((
                    "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG",
                    "WATT_PER_KILOGRAM",
                    powerW / massKg
                ))
            }
        }

        // 2. Energies and takeoff momentum.
        if let massKg, let jumpHeightM {
            let takeoffVelocity = firstValue(in: metrics, key: "TAKEOFF_VELOCITY_MPS")
                .flatMap { $0.isFinite && $0 > 0.0 ? $0 : nil }
                ?? (2.0 * JumpMath.gravity * jumpHeightM).squareRoot()
            values.append((
                "ESTIMATED_POTENTIAL_ENERGY_J", "JOULE",
                massKg * JumpMath.gravity * jumpHeightM
            ))
            values.append((
                "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J", "JOULE",
                0.5 * massKg * takeoffVelocity * takeoffVelocity
            ))
            values.append((
                "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS", "KILOGRAM_METER_PER_SECOND",
                massKg * takeoffVelocity
            ))
        }

        // 3. Relatives to stature.
        if let statureCm, let jumpHeightCm {
            values.append((
                "RELATIVE_JUMP_HEIGHT_PERCENT", "PERCENT",
                100.0 * jumpHeightCm / statureCm
            ))
        }
        if let statureCm, let distanceM, protocolKey == .horizontal {
            values.append((
                "RELATIVE_HORIZONTAL_DISTANCE_PERCENT", "PERCENT",
                100.0 * distanceM / (statureCm / 100.0)
            ))
        }

        // Only finite, non-negative results survive (Kotlin `.filter`).
        let filtered = values.filter { $0.value.isFinite && $0.value >= 0.0 }

        // SavedMetric's throwing initializer can only fail here on ordinal
        // overflow past Int32.max (every key/unit/value above is valid by
        // construction); such a metric is dropped rather than trapping.
        var result: [SavedMetric] = []
        result.reserveCapacity(filtered.count)
        for (index, entry) in filtered.enumerated() {
            if let metric = try? SavedMetric(
                key: entry.key,
                unit: entry.unit,
                value: entry.value,
                ordinal: startingOrdinal + index
            ) {
                result.append(metric)
            }
        }
        return result
    }

    private static func firstValue(in metrics: [SavedMetric], key: String) -> Double? {
        metrics.first(where: { $0.key == key })?.value
    }

    private static func firstPositiveValue(in metrics: [SavedMetric], key: String) -> Double? {
        firstValue(in: metrics, key: key).flatMap { $0 > 0.0 ? $0 : nil }
    }
}
