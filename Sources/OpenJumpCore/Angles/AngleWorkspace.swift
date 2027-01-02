/// Interaction rules shared by manual measurements and guided assessments.
public enum AngleWorkspace {
    public static func acceptsPoint(completed: Int, pending: Int, adding: Bool) -> Bool {
        completed == 0 || pending > 0 || adding
    }

    /// The playhead stays fixed as the strip moves under it.
    public static func scrub(from origin: Int, translation: Double, width: Double, count: Int, zoom: Double) -> Int {
        guard count > 1, width > 0, translation.isFinite else { return 0 }
        let last = Double(count - 1)
        let offset = translation / width * last / max(1, zoom)
        return Int(min(last, max(0, Double(origin) - offset)).rounded())
    }

    public struct Observation: Identifiable {
        public let index: Int
        public let degrees: Double
        public var id: Int { index }
    }

    /// Match by mark name within one assessment. Never infer samples between observations.
    public static func observations(_ rows: [(Int, String, Double)], named name: String) -> [Observation] {
        let matches = rows.filter { $0.1 == name && $0.2.isFinite }
        let grouped = Dictionary(grouping: matches, by: { $0.0 })
        return grouped.compactMap { index, values -> Observation? in
            guard values.count == 1, let value = values.first else { return nil }
            return Observation(index: index, degrees: value.2)
        }.sorted { $0.index < $1.index }
    }
}

public extension SavedAngleMark {
    func reading(formula: AngleReadingFormula) -> AngleClinicalReading? {
        guard case .measured(let degrees) = AngleGeometry.measure(markers: markers) else { return nil }
        return AngleClinicalMath.evaluate(markers: markers, rawInteriorDegrees: degrees, formula: formula)
    }
}
