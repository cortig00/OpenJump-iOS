#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import OpenJumpCore

/// Import workflow for third-party app CSV exports (currently MyJump 2).
/// Follows the same preview-before-write and off-main file-handling pattern
/// as `BackupRestoreView`. Existing OpenJump rows are never overwritten.
struct ExternalAppImportView: View {
    @ObservedObject var state: AppState
    let source: ExternalAppSource
    @Environment(\.openJumpTheme) private var theme

    @State private var showImporter = false
    @State private var preparing = false
    @State private var busy = false
    @State private var preparationTask: Task<Void, Never>?
    @State private var viewVisible = true

    @State private var preview: ExternalImportPreview?
    @State private var athleteTargets: [String: ExternalAthleteTarget] = [:]
    @State private var includeLoadedJumps = true
    @State private var importTeamsAsGroups = true
    @State private var report: ExternalImportReport?
    @State private var errorMessage: String?

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var activeAthletes: [Athlete] { state.athletes.filter { $0.archivedAt == nil } }

    private func text(_ key: String) -> String {
        AppText.string(key, language: language)
    }

    private var navigationTitle: String {
        switch source {
        case .myJump2: return text("externalImport.myJump2.title")
        }
    }

    private var pendingNewCount: Int {
        preview?.newJumpCount(includeLoaded: includeLoadedJumps) ?? 0
    }

    var body: some View {
        SettingsPage {
            pickerCard
            if preparing {
                SettingsCard {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        ProgressView()
                        Text(text("externalImport.preparing"))
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("externalImport.preparing")
                }
            }
            if let preview {
                previewCard(preview)
                athleteMappingCard(preview)
                if !preview.document.teamNames.isEmpty || preview.document.loadedJumpCount > 0 {
                    optionsCard(preview)
                }
                notesAndConfirmCard(preview)
            }
            if busy {
                SettingsCard {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            if let report {
                reportCard(report)
            }
            if let errorMessage {
                SettingsCard {
                    Text(verbatim: errorMessage)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("externalImport.error")
                }
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            handlePickedFile(result)
        }
        .onAppear { viewVisible = true }
        .onDisappear {
            viewVisible = false
            if !busy {
                preparationTask?.cancel()
                preparationTask = nil
                preparing = false
            }
        }
        .interactiveDismissDisabled(busy || preparing)
    }

    private var pickerCard: some View {
        SettingsCard {
            Label("CSV · MyJump 2", systemImage: "tablecells")
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
            Text(text("externalImport.myJump2.hint"))
                .font(.footnote)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            if preview == nil {
                OpenJumpPrimaryButton(
                    title: text("externalImport.chooseFile"),
                    systemImage: "folder",
                    disabled: busy || preparing
                ) {
                    showImporter = true
                }
                .accessibilityIdentifier("externalImport.chooseFile")
            } else {
                OpenJumpSecondaryButton(
                    title: text("externalImport.chooseFile"),
                    systemImage: "folder"
                ) {
                    showImporter = true
                }
                .disabled(busy || preparing)
                .accessibilityIdentifier("externalImport.chooseFile")
            }
        }
    }

    private func previewCard(_ preview: ExternalImportPreview) -> some View {
        let doc = preview.document
        let orderedProtocols = SavedProtocol.allCases.filter { (doc.protocolCounts[$0] ?? 0) > 0 }
        let skippedExisting = includeLoadedJumps
            ? preview.alreadyImportedCount
            : (preview.alreadyImportedCount - preview.alreadyImportedLoadedCount)
        return SettingsCard(text("externalImport.preview.title")) {
            VStack(spacing: 8) {
                if let range = doc.dateRange {
                    let from = range.lowerBound.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
                    let to = range.upperBound.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
                    LabeledContent(text("externalImport.preview.dateRange")) {
                        Text(verbatim: from == to ? from : "\(from) – \(to)")
                            .monospacedDigit()
                    }
                }
                countRow(text("externalImport.preview.toImport"), pendingNewCount)
                    .accessibilityIdentifier("externalImport.preview.toImport")

                ForEach(orderedProtocols, id: \.self) { proto in
                    countRow(AppText.string(proto.titleKey, language: language), doc.protocolCounts[proto] ?? 0)
                }

                if skippedExisting > 0 {
                    countRow(text("externalImport.preview.alreadyImported"), skippedExisting)
                }
                if doc.skippedUnsupportedProtocolCount > 0 {
                    countRow(text("externalImport.preview.unsupported"), doc.skippedUnsupportedProtocolCount)
                }
                if doc.skippedInvalidRowCount > 0 {
                    countRow(text("externalImport.preview.invalid"), doc.skippedInvalidRowCount)
                }
            }

            if doc.normalizedDropHeightCount > 0 {
                Text(String(
                    format: text("externalImport.preview.boxHeightNormalized"),
                    locale: locale,
                    doc.normalizedDropHeightCount
                ))
                .font(.footnote)
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func athleteMappingCard(_ preview: ExternalImportPreview) -> some View {
        SettingsCard(text("externalImport.athletes.title")) {
            VStack(spacing: 12) {
                ForEach(Array(preview.document.athletes.enumerated()), id: \.element.id) { index, athlete in
                    if index > 0 {
                        Divider().overlay(theme.outlineVariant.opacity(0.45))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: athlete.displayName)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(theme.onSurface)
                            Spacer(minLength: 8)
                            Text(String(
                                format: text("externalImport.athletes.jumpCount"),
                                locale: locale,
                                athlete.jumpCount
                            ))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.onSurfaceVariant)
                        }
                        Picker(athlete.displayName, selection: binding(for: athlete.normalizedKey)) {
                            Text(String(
                                format: text("externalImport.athletes.createNew"),
                                locale: locale,
                                athlete.displayName
                            ))
                            .tag(ExternalAthleteTarget.createNew)
                            ForEach(activeAthletes) { existing in
                                Text(verbatim: existing.name)
                                    .tag(ExternalAthleteTarget.existing(existing.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("externalImport.athlete.\(index)")
                    }
                }
            }
        }
    }

    private func optionsCard(_ preview: ExternalImportPreview) -> some View {
        let doc = preview.document
        return SettingsCard(text("externalImport.options.title")) {
            if !doc.teamNames.isEmpty {
                Toggle(isOn: $importTeamsAsGroups) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(text("externalImport.options.importTeams"))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: doc.teamNames.joined(separator: ", "))
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
                .tint(theme.primary)
                .disabled(busy)
                .accessibilityIdentifier("externalImport.option.teams")
            }
            if doc.loadedJumpCount > 0 {
                Toggle(isOn: $includeLoadedJumps) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(
                            format: text("externalImport.options.includeLoaded"),
                            locale: locale,
                            doc.loadedJumpCount
                        ))
                        .font(.subheadline.weight(.semibold))
                        Text(text("externalImport.options.includeLoadedHint"))
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(theme.primary)
                .disabled(busy)
                .accessibilityIdentifier("externalImport.option.loaded")
            }
        }
    }

    private func notesAndConfirmCard(_ preview: ExternalImportPreview) -> some View {
        SettingsCard {
            Text(text("externalImport.preview.recomputedNote"))
                .font(.footnote)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)

            if pendingNewCount == 0 {
                Text(text("externalImport.preview.nothingNew"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }

            OpenJumpPrimaryButton(
                title: String(format: text("externalImport.confirm"), locale: locale, pendingNewCount),
                systemImage: "arrow.down.doc",
                disabled: busy || preparing || pendingNewCount == 0
            ) {
                Task { await executeImport() }
            }
            .accessibilityIdentifier("externalImport.confirm")
        }
    }

    private func reportCard(_ report: ExternalImportReport) -> some View {
        SettingsCard(text("externalImport.done.title")) {
            VStack(spacing: 8) {
                countRow(text("externalImport.done.jumpsImported"), report.jumpsImported)
                if report.athletesCreated > 0 {
                    countRow(text("externalImport.done.athletesCreated"), report.athletesCreated)
                }
                if report.athletesLinked > 0 {
                    countRow(text("externalImport.done.athletesLinked"), report.athletesLinked)
                }
                if report.groupsCreated > 0 {
                    countRow(text("externalImport.done.groupsCreated"), report.groupsCreated)
                }
                if report.jumpsSkippedExisting > 0 {
                    countRow(text("externalImport.preview.alreadyImported"), report.jumpsSkippedExisting)
                }
                if report.jumpsSkippedLoaded > 0 {
                    countRow(text("externalImport.done.skippedLoaded"), report.jumpsSkippedLoaded)
                }
                if report.jumpsSkippedUnsupported > 0 {
                    countRow(text("externalImport.preview.unsupported"), report.jumpsSkippedUnsupported)
                }
                if report.jumpsSkippedInvalid > 0 {
                    countRow(text("externalImport.preview.invalid"), report.jumpsSkippedInvalid)
                }
            }
            .accessibilityIdentifier("externalImport.report")
        }
    }

    private func countRow(_ label: String, _ value: Int) -> some View {
        LabeledContent(label) {
            Text(value.formatted(.number.locale(locale)))
                .monospacedDigit()
        }
    }

    private func binding(for normalizedAthleteKey: String) -> Binding<ExternalAthleteTarget> {
        Binding(
            get: { athleteTargets[normalizedAthleteKey] ?? .createNew },
            set: { athleteTargets[normalizedAthleteKey] = $0 }
        )
    }

    private func handlePickedFile(_ result: Result<URL, Error>) {
        guard viewVisible, !busy, !preparing else { return }
        preview = nil
        athleteTargets = [:]
        report = nil
        errorMessage = nil

        let selectedURL: URL
        switch result {
        case .success(let url):
            selectedURL = url
        case .failure(let error):
            let cocoa = error as NSError
            if cocoa.domain == NSCocoaErrorDomain && cocoa.code == CocoaError.Code.userCancelled.rawValue {
                return
            }
            errorMessage = text("externalImport.error.failed")
            return
        }

        guard let store = state.store else {
            errorMessage = text("externalImport.error.failed")
            return
        }

        preparing = true
        let scoped = selectedURL.startAccessingSecurityScopedResource()
        let timeZone = TimeZone.current
        let sourceApp = source

        preparationTask?.cancel()
        preparationTask = Task {
            do {
                let document = try await Task.detached(priority: .userInitiated) { () -> ExternalImportDocument in
                    defer { if scoped { selectedURL.stopAccessingSecurityScopedResource() } }
                    let values = try selectedURL.resourceValues(forKeys: [.fileSizeKey])
                    if let size = values.fileSize, size > MyJump2CsvParser.maxInputBytes {
                        throw ExternalImportError.tooLarge
                    }
                    let data = try Data(contentsOf: selectedURL)
                    switch sourceApp {
                    case .myJump2:
                        return try MyJump2CsvParser.parse(data: data, timeZone: timeZone)
                    }
                }.value
                guard !Task.isCancelled else { return }

                let inspected = try await store.inspectExternalImport(document)
                guard !Task.isCancelled else { return }

                var initialTargets: [String: ExternalAthleteTarget] = [:]
                for athlete in inspected.document.athletes {
                    if let suggested = inspected.suggestedAthleteLinks[athlete.normalizedKey] {
                        initialTargets[athlete.normalizedKey] = .existing(suggested)
                    } else {
                        initialTargets[athlete.normalizedKey] = .createNew
                    }
                }

                preview = inspected
                athleteTargets = initialTargets
                includeLoadedJumps = true
                importTeamsAsGroups = true
                errorMessage = nil
                report = nil
                preparing = false
                preparationTask = nil
            } catch {
                preparing = false
                preparationTask = nil
                if !Task.isCancelled {
                    errorMessage = localizedError(error)
                }
            }
        }
    }

    private func executeImport() async {
        guard let preview, let store = state.store, !busy, !preparing else { return }
        busy = true
        defer { busy = false }
        let notePrefix: String
        switch source {
        case .myJump2:
            notePrefix = text("externalImport.myJump2.sourceLabel")
        }
        let options = ExternalImportOptions(
            athleteTargets: athleteTargets,
            includeLoadedJumps: includeLoadedJumps,
            importTeamsAsGroups: importTeamsAsGroups,
            fillMissingAthleteWeight: true,
            notePrefix: notePrefix
        )
        do {
            let result = try await store.executeExternalImport(preview.document, options: options)
            report = result
            self.preview = nil
            athleteTargets = [:]
            errorMessage = nil
            try? await state.refresh()
            state.historyDidCommit()
        } catch {
            errorMessage = localizedError(error)
        }
    }

    private func localizedError(_ error: Error) -> String {
        if StorageFailureClassifier.isOutOfSpace(error) {
            return text("error.storageFull")
        }
        if let importError = error as? ExternalImportError {
            switch importError {
            case .tooLarge: return text("externalImport.error.tooLarge")
            case .emptyFile: return text("externalImport.error.empty")
            case .invalidFormat: return text("externalImport.error.invalidFormat")
            case .noSupportedRows: return text("externalImport.error.noSupportedRows")
            }
        }
        return text("externalImport.error.failed")
    }
}
#endif
