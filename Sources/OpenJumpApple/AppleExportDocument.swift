#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import OpenJumpCore

extension AppleExportFormat {
    var contentType: UTType {
        switch self {
        case .jsonBackup: return .json
        case .analyticalCSV: return .commaSeparatedText
        case .mediaBackup: return .zip
        }
    }
    var includesStructuredBackup: Bool { self != .analyticalCSV }
}

enum AppleExportDocumentError: Error, Equatable { case importNotSupported }

/// Immutable bytes for a user-chosen Files destination. This is not an import
/// seam: FileDocument's required reading initializer deliberately rejects reads.
struct AppleExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText, .zip] }
    static var writableContentTypes: [UTType] { readableContentTypes }
    let data: Data
    let format: AppleExportFormat

    init(data: Data, format: AppleExportFormat) { self.data = data; self.format = format }
    init(configuration: ReadConfiguration) throws {
        self.data = try Self.rejectImportedContent()
        self.format = .jsonBackup
    }
    static func rejectImportedContent() throws -> Data { throw AppleExportDocumentError.importNotSupported }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { fileRepresentation() }
    func fileRepresentation() -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    static func filename(format: AppleExportFormat, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        let timestamp = formatter.string(from: date)
        let kind: String
        switch format {
        case .jsonBackup: kind = "apple-data"
        case .analyticalCSV: kind = "analysis"
        case .mediaBackup: kind = "apple-media-backup"
        }
        // FileExporter supplies the selected type's extension; no owner, source
        // video filename, private path or localized user text enters this name.
        return "OpenJump-" + kind + "-" + timestamp
    }
}

@MainActor
struct AppleDataExportView: View {
    @ObservedObject var state: AppState
    @State private var preparing = false
    @State private var snapshot: AppleExportResult?
    @State private var document: AppleExportDocument?
    @State private var showingExporter = false
    @State private var includeArchivedVideos = false
    @State private var mediaSummary: AppleMediaBackupExportResult?
    @State private var mediaURL: URL?
    @State private var mediaExportDirectory: URL?
    @State private var showMediaShare = false
    @State private var exportTask: Task<Void, Never>?
    @State private var messageKey: String?
    private var language: AppLanguage { state.preferences.language }

    var body: some View {
        SettingsPage {
            SettingsCard {
                Text(AppText.string("export.scope", language: language))
                Text(AppText.string("export.privacy", language: language))
                    .font(.footnote)
                    .accessibilityIdentifier("export.privacy")
            }
            SettingsCard {
                OpenJumpSecondaryButton(title: AppText.string("export.csv", language: language), systemImage: "tablecells") {
                    prepare(.analyticalCSV)
                }
                    .accessibilityIdentifier("export.csv")
                OpenJumpSecondaryButton(title: AppText.string("export.json", language: language), systemImage: "doc.badge.gearshape") {
                    prepare(.jsonBackup)
                }
                    .accessibilityIdentifier("export.json")
            }
            .disabled(preparing || showingExporter || showMediaShare || state.store == nil)
            SettingsCard(AppText.string("export.mediaBackup", language: language)) {
                Toggle(isOn: $includeArchivedVideos) {
                    Text(AppText.string("export.includeVideos", language: language))
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(preparing || showingExporter || showMediaShare)
                .accessibilityIdentifier("export.includeVideos")
                Text(AppText.string("export.includeVideosHint", language: language))
                    .font(.footnote).foregroundStyle(.secondary)
                OpenJumpSecondaryButton(title: AppText.string("export.mediaBackup", language: language), systemImage: "externaldrive.badge.checkmark") {
                    prepareMediaBackup()
                }
                    .accessibilityIdentifier("export.mediaBackup")
                    .disabled(preparing || showingExporter || showMediaShare || state.store == nil)
                if preparing {
                    ProgressView(AppText.string("export.preparing", language: language))
                        .accessibilityIdentifier("export.preparing")
                }
            }
            if let snapshot {
                SettingsCard(AppText.string("export.preview", language: language)) {
                    Text(AppText.string(
                        snapshot.format == .analyticalCSV ? "export.csv" : "export.json",
                        language: language
                    ))
                        .font(.headline)
                    if snapshot.format.includesStructuredBackup {
                        previewRow("export.profiles", snapshot.profileCount, "profiles")
                        previewRow("groups.title", snapshot.groupCount, "groups")
                    }
                    previewRow("export.measurements", snapshot.measurementCount, "measurements")
                    previewRow("export.metrics", snapshot.metricCount, "metrics")
                    if snapshot.format.includesStructuredBackup {
                        previewRow("backup.mobility", snapshot.mobilityCount, "mobility")
                        previewRow("backup.angles", snapshot.angleAnalysisCount, "angles")
                        previewRow("fvp.title", snapshot.fvpAssessmentCount, "fvp")
                        previewRow("encoder.title", snapshot.encoderSessionCount, "encoder")
                        Text(AppText.string("export.jsonExclusions", language: language))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("export.preview")
                SettingsCard {
                    OpenJumpPrimaryButton(title: AppText.string("export.save", language: language), systemImage: "folder") {
                        document = AppleExportDocument(data: snapshot.data, format: snapshot.format)
                        showingExporter = true
                    }
                    .frame(minHeight: 48)
                    .disabled(preparing || showingExporter)
                    .accessibilityIdentifier("export.save")
                }
            }
            if let mediaSummary {
                SettingsCard(AppText.string("export.preview", language: language)) {
                    Text(AppText.string("export.mediaBackup", language: language))
                        .font(.headline)
                    previewRow("export.profiles", mediaSummary.profileCount, "profiles")
                    previewRow("groups.title", mediaSummary.groupCount, "groups")
                    previewRow("export.measurements", mediaSummary.measurementCount, "measurements")
                    previewRow("export.metrics", mediaSummary.metricCount, "metrics")
                    previewRow("backup.mobility", mediaSummary.mobilityCount, "mobility")
                    previewRow("backup.angles", mediaSummary.angleAnalysisCount, "angles")
                    previewRow("fvp.title", mediaSummary.fvpAssessmentCount, "fvp")
                    previewRow("encoder.title", mediaSummary.encoderSessionCount, "encoder")
                    previewRow("export.angleImages", mediaSummary.angleImageCount, "angleImages")
                    let archivedText = archivedVideoSummary(mediaSummary)
                    LabeledContent(AppText.string("export.archivedVideos", language: language)) {
                        Text(verbatim: archivedText)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(AppText.string("export.archivedVideos", language: language)))
                    .accessibilityValue(Text(verbatim: archivedText))
                    .accessibilityIdentifier("export.preview.archivedVideos")
                    Text(AppText.string(
                        includeArchivedVideos ? "export.mediaBackupScopeVideos" : "export.mediaBackupScope",
                        language: language
                    ))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("export.mediaPreview")
                SettingsCard {
                    OpenJumpPrimaryButton(title: AppText.string("export.save", language: language), systemImage: "square.and.arrow.up") {
                        state.preferences.lastBackupCreatedAt = Date()
                        showMediaShare = true
                    }
                    .frame(minHeight: 48)
                    .disabled(preparing || showMediaShare)
                    .accessibilityIdentifier("export.mediaSave")
                }
            }
            if let messageKey {
                SettingsCard {
                    Text(AppText.string(messageKey, language: language))
                        .accessibilityIdentifier("export.message")
                }
            }
        }
        .navigationTitle(AppText.string("export.title", language: language))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("export.content")
        .fileExporter(isPresented: $showingExporter, document: document,
                      contentType: snapshot?.format.contentType ?? .json,
                      defaultFilename: snapshot.map { AppleExportDocument.filename(format: $0.format, date: $0.createdAt) }) { result in
            document = nil
            switch result {
            case .success:
                // Do not persist/log the provider URL; user choice may sync it.
                if snapshot?.format == .jsonBackup {
                    state.preferences.lastBackupCreatedAt = Date()
                }
                messageKey = "export.saved"
            case .failure(let error):
                let cocoa = error as NSError
                if cocoa.domain == NSCocoaErrorDomain && cocoa.code == CocoaError.Code.userCancelled.rawValue {
                    messageKey = nil
                } else {
                    messageKey = "export.writeFailed"
                }
            }
        }
        .sheet(isPresented: $showMediaShare, onDismiss: {
            // The share sheet cannot report save vs cancel reliably; keep the
            // preview available and do not claim a file was saved.
            messageKey = nil
        }) {
            if let mediaURL {
                ShareActivityView(items: [mediaURL])
            }
        }
        .onChange(of: includeArchivedVideos) { _ in
            // The toggle must stay usable; changing it invalidates any media
            // preview/export produced with the previous scope.
            if mediaSummary != nil {
                cleanupMediaExport()
                messageKey = nil
            }
        }
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
            cleanupMediaExport()
        }
    }

    /// Locale-aware archived-video count/size. Zero videos show count only
    /// (no "Zero KB" size).
    private func archivedVideoSummary(_ summary: AppleMediaBackupExportResult) -> String {
        let count = summary.archivedVideoCount.formatted(.number.locale(state.preferences.effectiveLocale))
        guard summary.archivedVideoByteCount > 0 else { return count }
        let size = summary.archivedVideoByteCount.formatted(
            .byteCount(style: .file).locale(state.preferences.effectiveLocale)
        )
        return "\(count) · \(size)"
    }

    private func previewRow(_ key: String, _ count: Int, _ identifier: String) -> some View {
        let label = AppText.string(key, language: language)
        let value = count.formatted(.number.locale(state.preferences.effectiveLocale))
        return LabeledContent(label) { Text(verbatim: value) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityValue(Text(verbatim: value))
            .accessibilityIdentifier("export.preview.\(identifier)")
    }

    private func prepare(_ format: AppleExportFormat) {
        guard !preparing, !showingExporter, !showMediaShare else { return }
        guard let store = state.store else { messageKey = "export.invalidSnapshot"; return }
        prepareCommon()
        exportTask?.cancel()
        exportTask = Task {
            defer { preparing = false }
            do {
                // SQLiteStore's synchronous method runs on its actor, not this
                // view's executor, and contains no reentrant awaited page calls.
                let result = try await store.exportData(format: format)
                guard !Task.isCancelled else { return }
                snapshot = result
            } catch is CancellationError {
                messageKey = nil
            } catch {
                if !Task.isCancelled { messageKey = messageKey(for: error, media: false) }
            }
        }
    }

    private func prepareMediaBackup() {
        guard !preparing, !showingExporter, !showMediaShare else { return }
        guard let store = state.store else { messageKey = "export.invalidSnapshot"; return }
        guard let imageStore = try? PrivateAngleImageStore.defaultStore() else {
            messageKey = "export.mediaUnavailable"
            return
        }
        prepareCommon()
        let includeVideos = includeArchivedVideos
        let jumpVideos = state.savedJumpVideoDirectory
        let encoderVideos = state.savedEncoderVideoDirectory
        let available = DeviceStorage.availableCapacityBytes()
        preparing = true
        exportTask?.cancel()
        exportTask = Task {
            defer { preparing = false }
            let now = Date()
            let fm = FileManager.default
            let directory = fm.temporaryDirectory
                .appendingPathComponent("openjump-export-\(UUID().uuidString)", isDirectory: true)
            let url = directory.appendingPathComponent(
                AppleExportDocument.filename(format: .mediaBackup, date: now) + ".zip"
            )
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                mediaExportDirectory = directory
                let result = try await store.exportMediaBackup(
                    to: url,
                    imageStore: imageStore,
                    includeArchivedVideos: includeVideos,
                    archivedVideos: ArchivedVideoDirectories(jump: jumpVideos, encoder: encoderVideos),
                    createdAt: now,
                    availableCapacityBytes: available
                )
                guard !Task.isCancelled else {
                    try? fm.removeItem(at: directory)
                    return
                }
                mediaSummary = result
                mediaURL = url
                messageKey = nil
            } catch is CancellationError {
                try? fm.removeItem(at: directory)
                if mediaExportDirectory == directory { mediaExportDirectory = nil }
                messageKey = nil
            } catch {
                try? fm.removeItem(at: directory)
                if mediaExportDirectory == directory { mediaExportDirectory = nil }
                if !Task.isCancelled { messageKey = messageKey(for: error, media: true) }
            }
        }
    }

    private func prepareCommon() {
        preparing = true
        snapshot = nil
        document = nil
        mediaSummary = nil
        messageKey = nil
        cleanupMediaExport()
    }

    private func cleanupMediaExport() {
        if let directory = mediaExportDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        mediaExportDirectory = nil
        mediaURL = nil
        mediaSummary = nil
    }

    private func messageKey(for error: Error, media: Bool) -> String {
        if StorageFailureClassifier.isOutOfSpace(error) { return "error.storageFull" }
        switch error as? AppleDataExportError {
        case .tooLarge: return media ? "export.mediaTooLarge" : "export.tooLarge"
        case .mediaUnavailable: return "export.mediaUnavailable"
        case .invalidSnapshot: return "export.invalidSnapshot"
        default: return media ? "export.writeFailed" : "export.invalidSnapshot"
        }
    }
}
#endif
