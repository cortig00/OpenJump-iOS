#if os(iOS)
import SwiftUI
import OpenJumpCore

struct DualVideoHistoryItem: Identifiable {
    let id: String
    let isJump: Bool
    let source: DualVideoSavedSource
    let url: URL
    let athleteName: String
    let title: String
    let metricText: String
    let recordedAt: Date
    let notes: String
}

/// Picker for loading archived jump or encoder videos stored locally in OpenJump.
struct DualVideoHistoryPickerSheet: View {
    @ObservedObject var state: AppState
    let language: AppLanguage
    let locale: Locale
    let onSelect: (DualVideoHistoryItem) -> Void

    @Environment(\.dismiss) private var dismiss

    private enum Filter: String, CaseIterable, Identifiable {
        case all, jumps, encoder
        var id: String { rawValue }
    }

    @State private var items: [DualVideoHistoryItem] = []
    @State private var loading = true
    @State private var filter: Filter = .all
    @State private var query = ""
    @State private var selectedAthlete: String? = nil

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var athletes: [String] {
        Array(Set(items.map(\.athleteName).filter { !$0.isEmpty })).sorted()
    }

    private var filtered: [DualVideoHistoryItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            switch filter {
            case .all: break
            case .jumps: if !item.isJump { return false }
            case .encoder: if item.isJump { return false }
            }
            if let selectedAthlete, item.athleteName != selectedAthlete { return false }
            guard !q.isEmpty else { return true }
            return item.athleteName.lowercased().contains(q)
                || item.title.lowercased().contains(q)
                || item.metricText.lowercased().contains(q)
                || item.notes.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("", selection: $filter) {
                    Text(text("angles.dual.historyFilterAll")).tag(Filter.all)
                    Text(text("angles.dual.historyFilterJumps")).tag(Filter.jumps)
                    Text(text("angles.dual.historyFilterEncoder")).tag(Filter.encoder)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if loading {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if filtered.isEmpty {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "film.stack")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(text("angles.dual.historyEmpty"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    Spacer()
                } else {
                    List(filtered) { item in
                        Button {
                            onSelect(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.isJump ? "figure.jumprope" : "scalemass.fill")
                                    .font(.title3)
                                    .foregroundStyle(item.isJump ? .mint : .cyan)
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(verbatim: item.title).font(.subheadline.bold())
                                        if !item.athleteName.isEmpty {
                                            Text(verbatim: "· " + item.athleteName)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .lineLimit(1)
                                    HStack(spacing: 8) {
                                        if !item.metricText.isEmpty {
                                            Text(verbatim: item.metricText)
                                                .font(.caption.bold().monospacedDigit())
                                                .foregroundStyle(item.isJump ? .mint : .cyan)
                                        }
                                        Text(item.recordedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(text("angles.dual.historyTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) { dismiss() }
                }
                if !athletes.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button(text("angles.dual.historyFilterAll")) { selectedAthlete = nil }
                            Divider()
                            ForEach(athletes, id: \.self) { name in
                                Button(name) { selectedAthlete = name }
                            }
                        } label: {
                            Image(systemName: selectedAthlete == nil ? "person.crop.circle" : "person.crop.circle.fill")
                        }
                    }
                }
            }
        }
        .task { await loadItems() }
    }

    private func loadItems() async {
        loading = true
        defer { loading = false }
        guard let store = state.store else { return }
        let athleteNames = Dictionary(uniqueKeysWithValues: state.athletes.map { ($0.id, $0.name) })
        let jumpDir = state.savedJumpVideoDirectory
        let encoderDir = state.savedEncoderVideoDirectory
        var loaded: [DualVideoHistoryItem] = []

        let targetPerSource = 120
        let scanPageSize = 200
        let maxScanPages = 50

        var jumpCursor: (date: Date, id: UUID)? = nil
        var jumpPages = 0
        var jumpFound = 0
        while jumpFound < targetPerSource && jumpPages < maxScanPages {
            guard let page = try? await store.history(limit: scanPageSize, before: jumpCursor) else { break }
            for m in page.items {
                guard let url = SavedJumpVideoStore.videoURL(for: m.id, baseDirectory: jumpDir) else { continue }
                let athlete = m.ownerID.flatMap { athleteNames[$0] } ?? ""
                let title = AppText.string(m.protocolKey.titleKey, language: language)
                let height = m.metrics.first { $0.key.uppercased().contains("HEIGHT") }
                    ?? m.metrics.first { $0.unit.uppercased().contains("CM") || $0.unit.uppercased().contains("CENTIMETER") }
                let metricText: String
                if let height {
                    let formatted = height.value.formatted(.number.precision(.fractionLength(1)).locale(locale))
                    metricText = "\(formatted) cm"
                } else {
                    metricText = ""
                }
                loaded.append(DualVideoHistoryItem(
                    id: "jump-\(m.id.uuidString)",
                    isJump: true,
                    source: .archivedJump(m.id),
                    url: url,
                    athleteName: athlete,
                    title: title,
                    metricText: metricText,
                    recordedAt: m.recordedAt,
                    notes: m.notes ?? ""
                ))
                jumpFound += 1
                if jumpFound >= targetPerSource { break }
            }
            guard let next = page.nextBefore else { break }
            jumpCursor = next
            jumpPages += 1
        }

        var encoderCursor: (date: Date, id: UUID)? = nil
        var encoderPages = 0
        var encoderFound = 0
        while encoderFound < targetPerSource && encoderPages < maxScanPages {
            guard let sessions = try? await store.encoderSessions(
                limit: scanPageSize, includeTraces: false, beforeCursor: encoderCursor
            ) else { break }
            for s in sessions {
                guard let url = SavedEncoderVideoStore.videoURL(for: s.id, baseDirectory: encoderDir) else { continue }
                let athlete = s.ownerID.flatMap { athleteNames[$0] } ?? ""
                let title = s.exercise.rawValue.replacingOccurrences(of: "_", with: " ").capitalized
                let loadText = s.loadKg > 0
                    ? s.loadKg.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + " kg"
                    : ""
                let mcvText = s.bestMcv.map {
                    $0.formatted(.number.precision(.fractionLength(2)).locale(locale)) + " m/s"
                } ?? ""
                let metric = [loadText, mcvText].filter { !$0.isEmpty }.joined(separator: " · ")
                loaded.append(DualVideoHistoryItem(
                    id: "enc-\(s.id.uuidString)",
                    isJump: false,
                    source: .archivedEncoder(s.id),
                    url: url,
                    athleteName: athlete,
                    title: title,
                    metricText: metric,
                    recordedAt: s.recordedAt,
                    notes: s.notes ?? ""
                ))
                encoderFound += 1
                if encoderFound >= targetPerSource { break }
            }
            guard sessions.count >= scanPageSize, let last = sessions.last else { break }
            encoderCursor = (last.recordedAt, last.id)
            encoderPages += 1
        }

        loaded.sort { $0.recordedAt > $1.recordedAt }
        items = loaded
    }
}
#endif
