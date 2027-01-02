#if os(iOS)
import OpenJumpCore
import SwiftUI

/// Dedicated Load–Velocity Profile screen matching Android 1.6 `LoadVelocityProfileScreen`.
@MainActor
struct EncoderLvpView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor

    let prepareSet: (EncoderExercise) -> Void
    @State private var exercise: EncoderExercise
    @State private var lvpResult: LvpComputationResult?

    init(state: AppState, initialExercise: EncoderExercise, prepareSet: @escaping (EncoderExercise) -> Void) {
        self.state = state
        self.prepareSet = prepareSet
        _exercise = State(initialValue: initialExercise)
    }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var isPounds: Bool { state.preferences.units.mass == .pounds }
    private var unitLabel: String { isPounds ? "lb" : "kg" }
    private var factor: Double { isPounds ? 2.20462262 : 1.0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                OpenJumpChipStrip(
                    items: EncoderExercise.allCases,
                    selection: exercise,
                    label: { encoderExerciseName($0, language: language) }
                ) { ex in
                    exercise = ex
                }

                switch lvpResult {
                case .valid(let valid):
                    OpenJumpCard {
                        VStack(spacing: 6) {
                            EncoderExperimentalBadge(language: language)
                            Text(AppText.string("encoder.lvp1rm", language: language).uppercased())
                                .font(.caption.weight(.bold))
                                .foregroundStyle(theme.onSurfaceVariant)
                            Text(verbatim: "\(EncoderParse.format(valid.estimatedExternal1RmKg * factor, locale: locale, decimals: 1)) \(unitLabel)")
                                .font(.system(size: 40, weight: .bold).monospacedDigit())
                                .foregroundStyle(theme.primary)
                                .accessibilityIdentifier("encoder.lvp1rm")
                            Text(verbatim: "MVT \(EncoderParse.formatSpeed(valid.mvtMps, units: state.preferences.units, locale: locale)) · v₀ \(EncoderParse.formatSpeed(valid.externalInterceptV0Mps, units: state.preferences.units, locale: locale))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    EncoderLvpChart(valid: valid, accent: accentColor, dataBlue: theme.dataBlue)
                        .accessibilityIdentifier("encoder.lvpChart")

                    if !valid.zones.isEmpty {
                        OpenJumpCard {
                            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                                Text(AppText.string("encoder.lvpZones", language: language))
                                    .font(.headline)
                                ForEach(valid.zones, id: \.percent1Rm) { zone in
                                    HStack {
                                        Text(verbatim: "\(zone.percent1Rm)%")
                                            .font(.subheadline.bold().monospacedDigit())
                                            .frame(width: 48, alignment: .leading)
                                        Spacer()
                                        if let load = zone.externalLoadKg {
                                            Text(verbatim: "\(EncoderParse.format(load * factor, locale: locale, decimals: 1)) \(unitLabel)")
                                                .font(.subheadline.monospacedDigit())
                                        } else {
                                            Text(verbatim: "—").foregroundStyle(.secondary)
                                        }
                                        Text(verbatim: EncoderParse.formatSpeed(zone.targetVelocityMps, units: state.preferences.units, locale: locale))
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .frame(width: 88, alignment: .trailing)
                                    }
                                }
                            }
                        }
                    }
                case .unavailable(_, _, let reason):
                    OpenJumpEmptyState(
                        title: AppText.string(reason == .insufficientLoads ? "encoder.lvpUnavailable" : "encoder.lvp", language: language),
                        systemImage: "chart.xyaxis.line",
                        description: Text(AppText.string("encoder.lvp.instructions", language: language))
                    ) {
                        OpenJumpPrimaryButton(
                            title: AppText.string("encoder.lvp.prepare", language: language),
                            systemImage: "plus"
                        ) {
                            prepareSet(exercise)
                        }
                        .accessibilityIdentifier("encoder.lvp.prepare")
                    }
                case nil:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                }

                OpenJumpCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(AppText.string("encoder.help.lvpTitle", language: language))
                            .font(.headline)
                        Text(AppText.string("encoder.help.lvpBody", language: language))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
                EncoderExperimentalNoticeCard(language: language)
            }
            .padding(OpenJumpSpacing.lg)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: AppText.string("encoder.lvp", language: language))
        .task(id: "\(exercise.rawValue)-\(state.historyRevision)-\(state.preferences.selectedAthleteID?.uuidString ?? "")") {
            await loadLvp()
        }
    }

    private func loadLvp() async {
        guard let store = state.store,
              let ownerID = state.preferences.selectedAthleteID ?? state.athletes.first(where: { $0.archivedAt == nil })?.id else {
            lvpResult = .unavailable(exercise: exercise, points: [], reason: .insufficientLoads)
            return
        }
        let sessions = (try? await store.encoderSessions(ownerID: ownerID, exercise: exercise, limit: 200, includeTraces: false)) ?? []
        guard !Task.isCancelled else { return }
        let records = sessions.compactMap { s -> LvpRecord? in
            guard let mcv = s.bestMcv else { return nil }
            return LvpRecord(sessionID: s.id, exercise: s.exercise, loadKg: s.loadKg, bestMcvMps: mcv, date: s.recordedAt)
        }
        let bodyWeight = state.athletes.first(where: { $0.id == ownerID })?.weightKg
        let points = LoadVelocityProfileEngine.aggregateByLoad(
            records: records, exercise: exercise, athleteBodyWeightKg: bodyWeight
        )
        lvpResult = LoadVelocityProfileEngine.compute(
            exercise: exercise, points: points, athleteBodyWeightKg: bodyWeight
        )
    }
}
#endif
