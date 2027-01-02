#if os(iOS)
import SwiftUI
import OpenJumpCore

// MARK: - Pure Trend Series Builder

enum FvpTrendMetric: String, CaseIterable, Identifiable {
    case pmax
    case f0
    case v0
    case imbalance

    var id: String { rawValue }

    var labelKey: String {
        switch self {
        case .pmax: return "fvp.trends.metric.pmax"
        case .f0: return "fvp.trends.metric.f0"
        case .v0: return "fvp.trends.metric.v0"
        case .imbalance: return "fvp.trends.metric.imbalance"
        }
    }

    var unit: String {
        switch self {
        case .pmax: return "W"
        case .f0: return "N"
        case .v0: return "m/s"
        case .imbalance: return "%"
        }
    }

    var decimals: Int {
        switch self {
        case .pmax: return 0
        case .f0: return 0
        case .v0: return 2
        case .imbalance: return 1
        }
    }
}

struct FvpTrendPoint: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let value: Double
    let assessment: SavedFvpAssessment
}

struct FvpTrendSummary: Equatable {
    let points: [FvpTrendPoint]
    let latest: FvpTrendPoint?
    let best: FvpTrendPoint?
    let deltaFromFirst: Double?
}

enum FvpTrendSeries {
    static func build(
        assessments: [SavedFvpAssessment],
        fvpProtocol: FvpProtocol,
        metric: FvpTrendMetric
    ) -> FvpTrendSummary {
        let filtered = assessments
            .filter { $0.fvpProtocol == fvpProtocol }
            .sorted {
                if $0.recordedAt != $1.recordedAt { return $0.recordedAt < $1.recordedAt }
                return $0.id.uuidString < $1.id.uuidString
            }

        let points: [FvpTrendPoint] = filtered.compactMap { item in
            let raw: Double?
            switch metric {
            case .pmax: raw = item.pmaxW
            case .f0: raw = item.f0N
            case .v0: raw = item.v0Mps
            case .imbalance:
                raw = fvpReconstructProfileAndPoints(for: item).profile.fvImbalancePercent
            }
            guard let val = raw, val.isFinite else { return nil }
            return FvpTrendPoint(id: item.id, date: item.recordedAt, value: val, assessment: item)
        }

        let latest = points.last
        let best: FvpTrendPoint? = {
            guard !points.isEmpty else { return nil }
            if metric == .imbalance {
                return points.min { abs($0.value) < abs($1.value) }
            }
            return points.max { $0.value < $1.value }
        }()
        let delta: Double? = (points.count >= 2) ? (points.last!.value - points.first!.value) : nil
        return FvpTrendSummary(points: points, latest: latest, best: best, deltaFromFirst: delta)
    }
}

// MARK: - Longitudinal F-V Trends View

struct FvpTrendsView: View {
    @ObservedObject var state: AppState
    var initialOwnerID: UUID? = nil
    var initialProtocol: FvpProtocol = .sj
    var isPushed: Bool = false

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss

    @State private var selectedOwnerID: UUID?
    @State private var selectedProtocol: FvpProtocol
    @State private var selectedMetric: FvpTrendMetric = .pmax
    @State private var assessments: [SavedFvpAssessment] = []
    @State private var loading = true
    @State private var selectedDetail: SavedFvpAssessment?

    init(
        state: AppState,
        initialOwnerID: UUID? = nil,
        initialProtocol: FvpProtocol = .sj,
        isPushed: Bool = false
    ) {
        self.state = state
        self.initialOwnerID = initialOwnerID
        self.initialProtocol = initialProtocol
        self.isPushed = isPushed
        _selectedOwnerID = State(initialValue: initialOwnerID ?? state.preferences.resolvedActiveAthleteID(in: state.athletes))
        _selectedProtocol = State(initialValue: initialProtocol)
    }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var summary: FvpTrendSummary {
        FvpTrendSeries.build(assessments: assessments, fvpProtocol: selectedProtocol, metric: selectedMetric)
    }

    var body: some View {
        if isPushed {
            content
        } else {
            NavigationStack {
                content
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                filterControls

                if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if summary.points.isEmpty {
                    OpenJumpEmptyState(
                        title: text("fvp.trends.empty"),
                        systemImage: "chart.xyaxis.line"
                    )
                } else {
                    summaryKPIs
                    trendChartCard
                    sessionsListCard
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: text("fvp.trends.title"))
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) { dismiss() }
                }
            }
        }
        .task(id: "\(selectedOwnerID?.uuidString ?? "none")|\(state.historyRevision)") {
            await load()
        }
        .fvpDestination($selectedDetail, state: state) {
            Task { await load() }
        }
    }

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if state.athletes.count > 1 {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    HStack {
                        Text(text("history.athlete"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Picker(text("history.athlete"), selection: $selectedOwnerID) {
                            ForEach(state.athletes) { athlete in
                                Text(verbatim: athlete.name).tag(Optional(athlete.id))
                            }
                        }
                        .labelsHidden()
                    }
                }
            }

            Picker(text("fvp.protocol"), selection: $selectedProtocol) {
                Text(text("protocol.SJ")).tag(FvpProtocol.sj)
                Text(text("protocol.CMJ")).tag(FvpProtocol.cmj)
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OpenJumpSpacing.xs) {
                    ForEach(FvpTrendMetric.allCases) { metric in
                        let selected = metric == selectedMetric
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { selectedMetric = metric }
                        } label: {
                            Text(text(metric.labelKey))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? theme.onPrimary : theme.onSurface)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(
                                    selected ? theme.primary : theme.surfaceContainerLow,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(selected ? Color.clear : theme.outlineVariant.opacity(0.45), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("fvp.trends.metric.\(metric.rawValue)")
                    }
                }
            }
        }
    }

    private var summaryKPIs: some View {
        let s = summary
        return HStack(spacing: OpenJumpSpacing.sm) {
            kpiCard(
                label: text("fvp.trends.latest"),
                value: s.latest.map { formatVal($0.value) } ?? "—"
            )
            kpiCard(
                label: text("fvp.trends.best"),
                value: s.best.map { formatVal($0.value) } ?? "—"
            )
            kpiCard(
                label: text("fvp.trends.delta"),
                value: s.deltaFromFirst.map { delta in
                    let prefix = delta > 0 ? "+" : ""
                    return "\(prefix)\(formatVal(delta))"
                } ?? "—"
            )
        }
    }

    private func kpiCard(label: String, value: String) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
                Text(verbatim: value)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var trendChartCard: some View {
        let pts = summary.points
        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack {
                    Text(text(selectedMetric.labelKey))
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text(verbatim: selectedMetric.unit)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant)
                }

                Canvas { context, size in
                    let leftPad: CGFloat = 44
                    let rightPad: CGFloat = 14
                    let topPad: CGFloat = 14
                    let bottomPad: CGFloat = 24
                    let plot = CGRect(
                        x: leftPad, y: topPad,
                        width: max(1, size.width - leftPad - rightPad),
                        height: max(1, size.height - topPad - bottomPad)
                    )

                    let vals = pts.map(\.value)
                    var minV = vals.min() ?? 0
                    var maxV = vals.max() ?? 1
                    if selectedMetric == .imbalance {
                        minV = min(minV, -15)
                        maxV = max(maxV, 15)
                    }
                    let span = max(maxV - minV, max(abs(maxV) * 0.1, 1.0))
                    let yMin = minV - span * 0.15
                    let yMax = maxV + span * 0.15

                    let minT = pts.first?.date.timeIntervalSince1970 ?? 0
                    let maxT = pts.last?.date.timeIntervalSince1970 ?? minT
                    let tSpan = max(maxT - minT, 1)

                    func x(_ date: Date) -> CGFloat {
                        guard pts.count > 1 else { return plot.midX }
                        let frac = (date.timeIntervalSince1970 - minT) / tSpan
                        return plot.minX + CGFloat(frac) * plot.width
                    }
                    func y(_ val: Double) -> CGFloat {
                        plot.maxY - CGFloat((val - yMin) / (yMax - yMin)) * plot.height
                    }

                    // Horizontal grid
                    for i in 0...3 {
                        let frac = Double(i) / 3.0
                        let val = yMin + (yMax - yMin) * frac
                        let py = y(val)
                        var line = Path()
                        line.move(to: CGPoint(x: plot.minX, y: py))
                        line.addLine(to: CGPoint(x: plot.maxX, y: py))
                        context.stroke(line, with: .color(theme.outlineVariant.opacity(0.32)), lineWidth: 0.7)
                        context.draw(
                            Text(verbatim: val.formatted(.number.precision(.fractionLength(selectedMetric.decimals)).locale(locale)))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(theme.onSurfaceVariant),
                            at: CGPoint(x: plot.minX - 6, y: py),
                            anchor: .trailing
                        )
                    }

                    // Optimal band for imbalance (-10% to +10%)
                    if selectedMetric == .imbalance {
                        let topY = y(10)
                        let botY = y(-10)
                        let band = CGRect(x: plot.minX, y: topY, width: plot.width, height: max(2, botY - topY))
                        context.fill(Path(band), with: .color(theme.positive.opacity(0.14)))
                    }

                    // Line
                    if pts.count > 1 {
                        var poly = Path()
                        for (idx, pt) in pts.enumerated() {
                            let c = CGPoint(x: x(pt.date), y: y(pt.value))
                            if idx == 0 { poly.move(to: c) } else { poly.addLine(to: c) }
                        }
                        context.stroke(poly, with: .color(accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }

                    // Dots
                    for pt in pts {
                        let c = CGPoint(x: x(pt.date), y: y(pt.value))
                        let dot = Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
                        context.fill(dot, with: .color(accentColor))
                        context.stroke(dot, with: .color(theme.surface), lineWidth: 1.5)
                    }

                    // First and last date labels
                    if let first = pts.first {
                        context.draw(
                            Text(verbatim: first.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)))
                                .font(.caption2)
                                .foregroundColor(theme.onSurfaceVariant),
                            at: CGPoint(x: plot.minX, y: plot.maxY + 8),
                            anchor: .topLeading
                        )
                    }
                    if pts.count > 1, let last = pts.last {
                        context.draw(
                            Text(verbatim: last.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)))
                                .font(.caption2)
                                .foregroundColor(theme.onSurfaceVariant),
                            at: CGPoint(x: plot.maxX, y: plot.maxY + 8),
                            anchor: .topTrailing
                        )
                    }
                }
                .frame(height: 220)
            }
        }
    }

    private var sessionsListCard: some View {
        let rows = summary.points.reversed()
        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, pt in
                    Button {
                        selectedDetail = pt.assessment
                    } label: {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pt.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Text(verbatim: "\(pt.assessment.conditionCount) \(text("history.unit.loads"))")
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer()
                            Text(verbatim: formatVal(pt.value))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(theme.primary)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if idx + 1 < rows.count {
                        Divider().overlay(theme.outlineVariant.opacity(0.35))
                    }
                }
            }
        }
    }

    private func formatVal(_ value: Double) -> String {
        let num = value.formatted(.number.precision(.fractionLength(selectedMetric.decimals)).locale(locale))
        return "\(num) \(selectedMetric.unit)"
    }

    private func load() async {
        guard let store = state.store, let ownerID = selectedOwnerID else {
            assessments = []
            loading = false
            return
        }
        loading = true
        assessments = (try? await store.fvpAssessments(ownerID: ownerID, limit: 200)) ?? []
        loading = false
    }
}
#endif
