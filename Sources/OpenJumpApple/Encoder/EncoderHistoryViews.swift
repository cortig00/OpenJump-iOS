#if os(iOS)
import OpenJumpCore
import SwiftUI

struct EncoderDetailView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State var session: SavedEncoderSession
    @State private var confirmDelete = false
    @State private var showHelpSheet = false
    @State private var videoURL: URL?
    @State private var videoExportContext: VideoExportContext?

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    private var analysis: EncoderAnalysis? { session.makeAnalysis() }
    private var ownerAthlete: Athlete? {
        session.ownerID.flatMap { id in state.athletes.first { $0.id == id } }
    }

    var body: some View {
        Group {
            if let analysis {
                EncoderResultView(
                    analysis: analysis,
                    session: session,
                    state: state,
                    localVideoURL: videoURL,
                    initialNotes: session.notes ?? "",
                    onSave: nil,
                    onRemoveRep: { ordinal in
                        guard let updated = try? EncoderAnalyzer.removeRepetition(analysis: analysis, ordinal: ordinal),
                              let store = state.store else { return }
                        let savedReps = updated.repetitions.map { SavedEncoderRepetition($0) }
                        Task {
                            try? await store.replaceEncoderSessionRepetitions(
                                id: session.id,
                                repetitions: savedReps,
                                bestMcv: updated.bestMcv,
                                setVelocityLoss: updated.setVelocityLoss
                            )
                            if let reloaded = try? await store.encoderSession(id: session.id) {
                                await MainActor.run { session = reloaded }
                            }
                            state.historyDidCommit()
                        }
                    },
                    onEditLoadAndNotes: { newLoadKg, newNotes, completion in
                        guard let store = state.store else {
                            completion(false)
                            return
                        }
                        Task {
                            do {
                                try await store.updateEncoderSessionLoadAndNotes(
                                    id: session.id, loadKg: newLoadKg, notes: newNotes
                                )
                                let reloaded = try? await store.encoderSession(id: session.id)
                                await MainActor.run {
                                    if let reloaded { session = reloaded }
                                    state.historyDidCommit()
                                    completion(true)
                                }
                            } catch {
                                await MainActor.run { completion(false) }
                            }
                        }
                    },
                    saving: false,
                    videoExportContext: videoExportContext,
                    onShowHelp: { showHelpSheet = true },
                    onDeleteSession: { confirmDelete = true }
                )
            } else {
                Text(AppText.string("encoder.errorGeneric", language: language))
                    .foregroundStyle(.secondary)
            }
        }
        .openJumpNavigationBar(title: encoderExerciseName(session.exercise, language: language))
        .toolbar(.hidden, for: .tabBar)
        .sheet(isPresented: $showHelpSheet) {
            EncoderHelpSheetView(language: language)
        }
        .task(id: session.id) {
            if session.trace.isEmpty, let store = state.store,
               let full = try? await store.encoderSession(id: session.id),
               !Task.isCancelled {
                session = full
            }
            await loadVideo()
        }
        .alert(
            AppText.string("encoder.delete", language: language),
            isPresented: $confirmDelete
        ) {
            Button(AppText.string("encoder.delete", language: language), role: .destructive) {
                Task { await delete() }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
    }

    private func delete() async {
        guard let store = state.store else { return }
        _ = try? await store.deleteEncoderSession(id: session.id)
        SavedEncoderVideoStore.delete(
            sessionID: session.id,
            baseDirectory: state.savedEncoderVideoDirectory
        )
        state.historyDidCommit()
        dismiss()
    }

    private func loadVideo() async {
        guard let url = SavedEncoderVideoStore.videoURL(
            for: session.id,
            baseDirectory: state.savedEncoderVideoDirectory
        ) else { return }
        videoURL = url
        guard let inspection = await EncoderVideoTracker.inspectVideo(url: url),
              let analysis else { return }
        videoExportContext = EncoderVideoExportContextBuilder.make(
            analysis: analysis,
            videoURL: url,
            inspection: inspection,
            athlete: ownerAthlete,
            recordedAt: session.recordedAt,
            language: language,
            locale: locale,
            units: state.preferences.units
        )
    }
}

extension View {
    // iOS 16 equivalent of navigationDestination(item:).
    func encoderDestination(_ selection: Binding<SavedEncoderSession?>, state: AppState) -> some View {
        navigationDestination(isPresented: Binding(
            get: { selection.wrappedValue != nil },
            set: { if !$0 { selection.wrappedValue = nil } }
        )) {
            if let session = selection.wrappedValue {
                EncoderDetailView(state: state, session: session)
                    .id(session.id)
            }
        }
    }
}
#endif
