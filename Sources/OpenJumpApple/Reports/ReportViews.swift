#if os(iOS)
import SwiftUI
import PDFKit
import UIKit
import OpenJumpCore

// MARK: - File lifecycle

/// Generates PDFs in a private temp directory with readable, PII-free filenames.
enum ReportFileStore {
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("OpenJumpReports", isDirectory: true)
    }

    static func write(data: Data, stem: String, date: Date = Date()) throws -> URL {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        let token = UUID().uuidString.prefix(4).lowercased()
        let url = directory.appendingPathComponent("OpenJump-\(stem)-\(day)-\(token).pdf")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }
}

// MARK: - AirPrint Helper

@MainActor
enum ReportAirPrint {
    static func present(url: URL, jobName: String) {
        guard UIPrintInteractionController.isPrintingAvailable,
              UIPrintInteractionController.canPrint(url) else { return }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = jobName
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true, completionHandler: nil)
    }
}

// MARK: - Annotated Angle Image Loader

/// Loads verified frozen PNGs off the main actor, renders their angle overlays
/// cleanly capped at 1200 px for crisp yet compact PDFs.
enum ReportAngleImageLoader {
    static func loadAnnotatedFrames(
        for analyses: [SavedAngleAnalysis],
        maxFrames: Int = 8,
        locale: Locale
    ) -> (items: [ReportImageItem], images: [String: UIImage]) {
        guard let store = try? PrivateAngleImageStore.defaultStore() else { return ([], [:]) }
        var items: [ReportImageItem] = []
        var images: [String: UIImage] = [:]
        var count = 0

        for analysis in analyses {
            let originPts = analysis.frames.first?.assignedPtsUs ?? 0
            for frame in analysis.frames.sorted(by: { $0.ordinal < $1.ordinal }) {
                if count >= maxFrames { break }
                autoreleasepool {
                    guard let data = try? store.readVerified(
                        key: frame.imageKey,
                        expectedSha256: frame.imageSha256,
                        expectedByteCount: frame.imageByteCount
                    ),
                          let sourceImage = UIImage(data: data) else { return }

                    let srcSize = CGSize(width: max(1, frame.imageWidth), height: max(1, frame.imageHeight))
                    let maxEdge: CGFloat = 1200
                    let scale = min(1.0, maxEdge / max(srcSize.width, srcSize.height))
                    let targetSize = CGSize(
                        width: max(1, (srcSize.width * scale).rounded()),
                        height: max(1, (srcSize.height * scale).rounded())
                    )
                    let angles = frame.marks.compactMap { mark -> OpenJumpCore.Angle? in
                        guard let id = try? AngleId(Int64(mark.ordinal + 1)) else { return nil }
                        return try? OpenJumpCore.Angle(
                            id: id,
                            name: mark.name,
                            colorArgb: mark.colorArgb,
                            visible: mark.visible,
                            markers: AngleMarkers(
                                a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                                b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                                c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                            )
                        )
                    }
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    format.opaque = true
                    let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
                        let rect = CGRect(origin: .zero, size: targetSize)
                        sourceImage.draw(in: rect)
                        AngleReferenceOverlayDrawing.drawAngles(
                            cgContext: ctx.cgContext,
                            angles: angles,
                            sourceSize: srcSize,
                            targetRect: rect,
                            formula: analysis.effectiveFormula,
                            darkPill: true,
                            locale: locale
                        )
                    }
                    let id = frame.id.uuidString
                    let rel = AngleStopwatch.formatDelta(fromPtsUs: originPts, toPtsUs: frame.assignedPtsUs, locale: locale)
                    let aspect = Double(targetSize.width / max(targetSize.height, 1))
                    items.append(ReportImageItem(
                        imageID: id,
                        caption: "#\(frame.assignedFrameIndex + 1)",
                        subtitle: rel,
                        aspectRatio: aspect
                    ))
                    images[id] = rendered
                    count += 1
                }
            }
        }
        return (items, images)
    }
}

// MARK: - Shared phase / error mapping

enum ReportPhase: Equatable {
    case working
    case ready(URL)
    case failed(String)
}

func reportErrorMessage(_ error: Error, language: AppLanguage, isSession: Bool = false) -> String {
    if let reportError = error as? ReportError {
        switch reportError {
        case .tooLarge:
            return AppText.string(isSession ? "report.tooLarge.session" : "report.tooLarge", language: language)
        case .empty:
            return AppText.string("report.empty", language: language)
        case .pdfWriteFailed:
            return AppText.string("report.writeFailed", language: language)
        case .invalidSnapshot:
            return AppText.string("report.failed", language: language)
        }
    }
    return AppText.string("report.failed", language: language)
}

// MARK: - Preview

struct ReportPDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .systemGroupedBackground
        view.document = PDFDocument(url: url)
        view.accessibilityIdentifier = "report.preview.pdf"
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document?.documentURL != url {
            uiView.document = PDFDocument(url: url)
        }
    }
}

struct ReportPreviewView: View {
    let url: URL
    let language: AppLanguage
    @State private var pageCount = 1

    var body: some View {
        VStack(spacing: 0) {
            ReportPDFKitView(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("report.privacy", language: language))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(verbatim: "\(pageCount) p.")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .padding(.vertical, OpenJumpSpacing.sm)
            .background(.bar)
        }
        .onAppear { pageCount = PDFDocument(url: url)?.pageCount ?? 1 }
        .onChange(of: url) { newURL in pageCount = PDFDocument(url: newURL)?.pageCount ?? 1 }
    }
}

// MARK: - Options Sheet (unified customization)

struct ReportOptionsCapabilities: Sendable {
    let showPeriod: Bool
    let showLayoutMode: Bool
    let showAthleteSections: Bool
    let showNotesToggle: Bool
    let showJumpExtras: Bool

    static let athlete = ReportOptionsCapabilities(showPeriod: true, showLayoutMode: true, showAthleteSections: true, showNotesToggle: true, showJumpExtras: false)
    static let testing = ReportOptionsCapabilities(showPeriod: false, showLayoutMode: true, showAthleteSections: false, showNotesToggle: false, showJumpExtras: false)
    static let jumpSession = ReportOptionsCapabilities(showPeriod: false, showLayoutMode: false, showAthleteSections: false, showNotesToggle: true, showJumpExtras: true)
    static let sessionWithNotes = ReportOptionsCapabilities(showPeriod: false, showLayoutMode: false, showAthleteSections: false, showNotesToggle: true, showJumpExtras: false)
    static let sessionMinimal = ReportOptionsCapabilities(showPeriod: false, showLayoutMode: false, showAthleteSections: false, showNotesToggle: false, showJumpExtras: false)
}

private struct ReportOptionsSheet: View {
    @Binding var options: ReportExportOptions
    let capabilities: ReportOptionsCapabilities
    let language: AppLanguage
    let onApply: () -> Void
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        NavigationStack {
            Form {
                Section(text("report.style")) {
                    Picker(text("report.style"), selection: $options.visualStyle) {
                        Text(text("report.style.modern")).tag(ReportVisualStyle.modern)
                        Text(text("report.style.brand")).tag(ReportVisualStyle.brand)
                        Text(text("report.style.printShort")).tag(ReportVisualStyle.print)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("report.options.style")
                }
                .listRowBackground(theme.surfaceContainerLow)

                if capabilities.showLayoutMode {
                    Section(text("report.layout")) {
                        Picker(text("report.layout"), selection: $options.layoutMode) {
                            ForEach(ReportLayoutMode.allCases) { mode in
                                Text(text(mode.titleKey)).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("report.options.layout")
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                if capabilities.showPeriod {
                    Section(text("history.period")) {
                        Picker(text("history.period"), selection: $options.period) {
                            ForEach(ReportPeriodOption.allCases) { option in
                                Text(text(option.titleKey)).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("report.athlete.period")
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                if capabilities.showAthleteSections {
                    Section(text("report.sections")) {
                        ForEach(ReportAthleteSection.allCases) { section in
                            Toggle(isOn: Binding(
                                get: { options.athleteSections.contains(section) },
                                set: { enabled in
                                    if enabled { options.athleteSections.insert(section) }
                                    else if options.athleteSections.count > 1 { options.athleteSections.remove(section) }
                                }
                            )) {
                                Text(text(section.titleKey))
                            }
                        }
                        if options.athleteSections.contains(.angles) {
                            Toggle(text("report.includeAngleImages"), isOn: $options.includeAngleImages)
                        }
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                if capabilities.showJumpExtras {
                    Section(text("report.sections")) {
                        Toggle(text("report.includeJumpPhotos"), isOn: $options.includeJumpPhotos)
                            .accessibilityIdentifier("report.options.includeJumpPhotos")
                        Toggle(text("report.includeTechnicalDetails"), isOn: $options.includeTechnicalDetails)
                            .accessibilityIdentifier("report.options.includeTechnicalDetails")
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                Section(text("report.section.coachNotes")) {
                    if capabilities.showNotesToggle {
                        Toggle(text("report.includeNotes"), isOn: $options.includeNotes)
                            .accessibilityIdentifier("report.options.includeNotes")
                    }
                    TextField(
                        "",
                        text: $options.coachComment,
                        prompt: Text(text("report.coachComment.placeholder"))
                            .foregroundColor(theme.onSurfaceVariant),
                        axis: .vertical
                    )
                        .lineLimit(2...5)
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .accessibilityIdentifier("report.options.coachComment")
                    Toggle(text("report.includeSignature"), isOn: $options.includeSignature)
                }
                .listRowBackground(theme.surfaceContainerLow)

                Section {
                    Text(text("report.privacy")).font(.footnote).foregroundStyle(theme.onSurfaceVariant)
                    Text(text("report.disclaimer")).font(.footnote).foregroundStyle(theme.onSurfaceVariant)
                }
                .listRowBackground(theme.surfaceContainerLow)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .tint(theme.primary)
            .navigationTitle(text("report.customize"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("report.apply")) {
                        dismiss()
                        onApply()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("report.options.apply")
                }
            }
        }
    }
}

// MARK: - Unified Preview-First Report Sheet

struct ReportRenderPayload: @unchecked Sendable {
    let document: ReportDocument
    let images: [String: UIImage]
    let limits: ReportLimits

    init(document: ReportDocument, images: [String: UIImage] = [:], limits: ReportLimits = ReportLimits(maxPages: 24)) {
        self.document = document
        self.images = images
        self.limits = limits
    }
}

enum ReportActiveSheet: Identifiable {
    case share(URL)
    case exporter(URL)

    var id: String {
        switch self {
        case .share(let url): return "share-\(url.lastPathComponent)"
        case .exporter(let url): return "export-\(url.lastPathComponent)"
        }
    }
}

private struct UnifiedReportPreviewSheet: View {
    let title: String
    let stem: String
    let closeAccessibilityID: String
    let isSession: Bool
    let capabilities: ReportOptionsCapabilities
    let initialOptions: ReportExportOptions
    let language: AppLanguage
    let locale: Locale
    let colorblindMode: Bool
    let buildPayload: @Sendable (ReportExportOptions, Date) async throws -> ReportRenderPayload

    @Environment(\.dismiss) private var dismiss
    @State private var options: ReportExportOptions
    @State private var draftOptions: ReportExportOptions
    @State private var showOptions = false
    @State private var phase: ReportPhase = .working
    @State private var activeSheet: ReportActiveSheet?
    @State private var generationTask: Task<Void, Never>?
    @State private var hasStarted = false

    init(
        title: String,
        stem: String,
        closeAccessibilityID: String = "report.preview.close",
        isSession: Bool = false,
        capabilities: ReportOptionsCapabilities,
        initialOptions: ReportExportOptions,
        language: AppLanguage,
        locale: Locale,
        colorblindMode: Bool,
        buildPayload: @escaping @Sendable (ReportExportOptions, Date) async throws -> ReportRenderPayload
    ) {
        self.title = title
        self.stem = stem
        self.closeAccessibilityID = closeAccessibilityID
        self.isSession = isSession
        self.capabilities = capabilities
        self.initialOptions = initialOptions
        self.language = language
        self.locale = locale
        self.colorblindMode = colorblindMode
        self.buildPayload = buildPayload
        _options = State(initialValue: initialOptions)
        _draftOptions = State(initialValue: initialOptions)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .working:
                    VStack(spacing: OpenJumpSpacing.md) {
                        ProgressView()
                        Text(AppText.string("report.preparing", language: language))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    VStack(spacing: OpenJumpSpacing.md) {
                        Text(verbatim: message)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("report.error")
                        Button(AppText.string("common.retry", language: language)) {
                            regenerate()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready(let url):
                    ReportPreviewView(url: url, language: language)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .frame(minHeight: 44)
                        .disabled(phase == .working)
                        .accessibilityIdentifier(closeAccessibilityID)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        draftOptions = options
                        showOptions = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(phase == .working)
                    .accessibilityLabel(AppText.string("report.customize", language: language))
                    .accessibilityIdentifier("report.preview.customize")

                    if case .ready(let url) = phase {
                        if UIPrintInteractionController.isPrintingAvailable {
                            Button {
                                ReportAirPrint.present(url: url, jobName: title)
                            } label: {
                                Image(systemName: "printer")
                                    .frame(width: 36, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(AppText.string("report.print", language: language))
                            .accessibilityIdentifier("report.preview.print")
                        }
                        Button {
                            activeSheet = .share(url)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(AppText.string("report.share", language: language))
                        .accessibilityIdentifier("report.preview.share")
                        Button {
                            activeSheet = .exporter(url)
                        } label: {
                            Image(systemName: "folder")
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(AppText.string("report.save", language: language))
                        .accessibilityIdentifier("report.preview.save")
                    }
                }
            }
        }
        .interactiveDismissDisabled(phase == .working)
        .onAppear {
            guard !hasStarted else { return }
            hasStarted = true
            regenerate()
        }
        .onDisappear {
            generationTask?.cancel()
            generationTask = nil
            ReportFileStore.cleanup()
        }
        .sheet(isPresented: $showOptions) {
            ReportOptionsSheet(
                options: $draftOptions,
                capabilities: capabilities,
                language: language
            ) {
                options = draftOptions
                regenerate()
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .share(let url): ShareActivityView(items: [url])
            case .exporter(let url): DocumentExporterView(url: url) { activeSheet = nil }
            }
        }
    }

    private func regenerate() {
        generationTask?.cancel()
        phase = .working
        let currentOptions = options
        let now = Date()
        let colorblind = colorblindMode
        let loc = locale
        let lang = language
        let sessionFlag = isSession
        let fileStem = stem
        generationTask = Task {
            do {
                let payload = try await buildPayload(currentOptions, now)
                let data = try await Task.detached(priority: .userInitiated) {
                    let layout = try ReportPDFRenderer.paginate(payload.document, limits: payload.limits)
                    return try ReportPDFRenderer.render(
                        document: payload.document,
                        layout: layout,
                        generatedAt: now,
                        images: payload.images,
                        colorblindMode: colorblind,
                        visualStyle: currentOptions.visualStyle,
                        branding: currentOptions.branding,
                        locale: loc
                    )
                }.value
                try Task.checkCancellation()
                let url = try ReportFileStore.write(data: data, stem: fileStem, date: now)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                phase = .ready(url)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(reportErrorMessage(error, language: lang, isSession: sessionFlag))
            }
        }
    }
}

// MARK: - Athlete report

struct AthleteReportSheet: View {
    @ObservedObject var state: AppState
    let athleteID: UUID

    var body: some View {
        let language = state.preferences.language
        let locale = state.preferences.effectiveLocale
        let units = state.preferences.units
        let store = state.store
        let targetID = athleteID
        let initialOptions = ReportExportOptions.makeDefault(from: state.preferences, includeNotes: false)

        UnifiedReportPreviewSheet(
            title: AppText.string("report.title.athlete", language: language),
            stem: "athlete-report",
            closeAccessibilityID: "report.athlete.close",
            capabilities: .athlete,
            initialOptions: initialOptions,
            language: language,
            locale: locale,
            colorblindMode: state.preferences.colorblindMode
        ) { opts, now in
            guard let store else { throw ReportError.empty }
            let bounds = opts.period.bounds(now: now)
            let limits = ReportLimits(maxPages: 24)
            let periodTitle = AppText.string(opts.period.titleKey, language: language)
            let snapshot = try await store.athleteReportSnapshot(
                ownerID: targetID,
                from: bounds.from,
                before: bounds.before,
                generatedAt: now,
                limits: limits
            )
            let angleTemplates = (try? await store.angleTemplates(includeArchived: true)) ?? []
            let loadAngles = opts.includeAngleImages && opts.athleteSections.contains(.angles) && opts.layoutMode == .complete
            return await Task.detached(priority: .userInitiated) {
                let loaded = loadAngles
                    ? ReportAngleImageLoader.loadAnnotatedFrames(for: Array(snapshot.angles.prefix(2)), maxFrames: 4, locale: locale)
                    : (items: [], images: [:])
                let doc = ReportContentBuilder.athleteReport(
                    snapshot: snapshot,
                    language: language,
                    units: units,
                    locale: locale,
                    periodTitle: periodTitle,
                    includeNotes: opts.includeNotes,
                    angleTemplates: angleTemplates,
                    angleImageItems: loaded.items,
                    options: opts
                )
                return ReportRenderPayload(document: doc, images: loaded.images, limits: limits)
            }.value
        }
    }
}

// MARK: - Session reports

enum ReportSessionRequest: Identifiable, Sendable {
    case measurement(SavedMeasurement, notes: String?, videoURL: URL? = nil)
    case angle(SavedAngleAnalysis)
    case encoder(SavedEncoderSession)
    case mobility(SavedMobilityEvaluation)
    case fvp(SavedFvpAssessment)

    var id: String {
        switch self {
        case .measurement(let value, _, _): return "measurement-\(value.id.uuidString)"
        case .angle(let value): return "angle-\(value.id.uuidString)"
        case .encoder(let value): return "encoder-\(value.sessionKey)-\(value.recordedAt.timeIntervalSince1970)"
        case .mobility(let value): return "mobility-\(value.id.uuidString)"
        case .fvp(let value): return "fvp-\(value.id.uuidString)"
        }
    }

    var titleKey: String {
        switch self {
        case .measurement: return "report.title.measurement"
        case .angle: return "report.title.angle"
        case .encoder: return "report.title.encoder"
        case .mobility: return "report.title.mobility"
        case .fvp: return "report.title.fvp"
        }
    }

    var fileStem: String {
        switch self {
        case .measurement: return "result-report"
        case .angle: return "angle-report"
        case .encoder: return "encoder-report"
        case .mobility: return "mobility-report"
        case .fvp: return "fvp-report"
        }
    }

    var supportsNotes: Bool {
        switch self {
        case .angle: return false
        case .measurement, .encoder, .mobility, .fvp: return true
        }
    }
}

struct SessionReportSheet: View {
    @ObservedObject var state: AppState
    let request: ReportSessionRequest

    var body: some View {
        let language = state.preferences.language
        let locale = state.preferences.effectiveLocale
        let units = state.preferences.units
        let store = state.store
        let savedJumpDir = state.savedJumpVideoDirectory
        let req = request
        let initialOptions = ReportExportOptions.makeDefault(from: state.preferences, includeNotes: req.supportsNotes)
        let capabilities: ReportOptionsCapabilities = {
            if case .measurement = req { return .jumpSession }
            return req.supportsNotes ? .sessionWithNotes : .sessionMinimal
        }()

        UnifiedReportPreviewSheet(
            title: AppText.string(req.titleKey, language: language),
            stem: req.fileStem,
            closeAccessibilityID: "report.session.close",
            isSession: true,
            capabilities: capabilities,
            initialOptions: initialOptions,
            language: language,
            locale: locale,
            colorblindMode: state.preferences.colorblindMode
        ) { opts, _ in
            guard let store else { throw ReportError.empty }
            let limits = ReportLimits(maxPages: 12, maxMeasurements: 1, maxMobility: 1, maxAngles: 1, maxFVP: 1, maxEncoder: 1)
            let roster = try await store.athletes(includeArchived: true)
            let angleTemplates = (try? await store.angleTemplates(includeArchived: true)) ?? []
            func athlete(_ id: UUID?) -> Athlete? {
                guard let id else { return nil }
                return roster.first(where: { $0.id == id })
            }

            switch req {
            case .measurement(let measurement, let notes, let directVideoURL):
                let reportAthlete = athlete(measurement.ownerID)
                let temporal: SavedTemporalAnalysis?
                let horizontal: SavedHorizontalSpatialData?
                if measurement.protocolKey == .horizontal {
                    temporal = nil
                    horizontal = try await store.horizontalSpatialData(measurementID: measurement.id)
                } else {
                    horizontal = nil
                    do { temporal = try await store.temporalAnalysis(measurementID: measurement.id) }
                    catch let error as StoreError where error == .notFound { temporal = nil }
                }
                let effectiveVideoURL = directVideoURL ?? ArchivedVideoStore.videoURL(
                    kind: .jump, entityID: measurement.id, baseDirectory: savedJumpDir
                )
                let loadedFrames: (items: [ReportImageItem], images: [String: UIImage])
                if opts.includeJumpPhotos, let effectiveVideoURL {
                    loadedFrames = await Self.loadJumpKeyFrames(
                        videoURL: effectiveVideoURL,
                        temporal: temporal,
                        horizontal: horizontal,
                        language: language,
                        locale: locale
                    )
                } else {
                    loadedFrames = ([], [:])
                }
                let context = await Self.buildMeasurementContext(
                    store: store,
                    measurement: measurement,
                    temporal: temporal,
                    keyFrameItems: loadedFrames.items,
                    language: language,
                    units: units,
                    locale: locale
                )
                let doc = ReportContentBuilder.measurementReport(
                    measurement: measurement,
                    athlete: reportAthlete,
                    temporal: temporal,
                    horizontal: horizontal,
                    language: language,
                    units: units,
                    locale: locale,
                    includeNotes: opts.includeNotes,
                    notesOverride: notes,
                    context: context,
                    options: opts
                )
                return ReportRenderPayload(document: doc, images: loadedFrames.images, limits: limits)

            case .angle(let analysis):
                let reportAthlete = athlete(analysis.ownerID)
                return await Task.detached(priority: .userInitiated) {
                    let loaded = ReportAngleImageLoader.loadAnnotatedFrames(for: [analysis], maxFrames: 8, locale: locale)
                    let doc = ReportContentBuilder.angleReport(
                        analysis: analysis,
                        athlete: reportAthlete,
                        language: language,
                        locale: locale,
                        angleTemplates: angleTemplates,
                        frameImageItems: loaded.items,
                        options: opts
                    )
                    return ReportRenderPayload(document: doc, images: loaded.images, limits: limits)
                }.value

            case .encoder(let session):
                let reportAthlete = athlete(session.ownerID)
                let context = await Self.buildEncoderContext(store: store, session: session)
                let doc = ReportContentBuilder.encoderReport(
                    session: session,
                    athlete: reportAthlete,
                    language: language,
                    units: units,
                    locale: locale,
                    includeNotes: opts.includeNotes,
                    context: context,
                    options: opts
                )
                return ReportRenderPayload(document: doc, limits: limits)

            case .mobility(let evaluation):
                let reportAthlete = athlete(evaluation.ownerID)
                let allAngles = (try? await store.angleAnalyses(ownerID: evaluation.ownerID, limit: 40)) ?? []
                let linkedAnalyses = allAngles.filter {
                    MobilityAngleLink.evaluationID(fromSessionKey: $0.sessionKey) == evaluation.id
                }
                let allMob = (try? await store.mobilityEvaluations(ownerID: evaluation.ownerID, limit: 12)) ?? []
                let prevMob = allMob.first(where: { $0.id != evaluation.id && $0.createdAt < evaluation.createdAt })
                let context = MobilityReportContext(previousEvaluation: prevMob)
                return await Task.detached(priority: .userInitiated) {
                    let loaded = ReportAngleImageLoader.loadAnnotatedFrames(for: linkedAnalyses, maxFrames: 4, locale: locale)
                    let doc = ReportContentBuilder.mobilityReport(
                        evaluation: evaluation,
                        athlete: reportAthlete,
                        language: language,
                        units: units,
                        locale: locale,
                        includeNotes: opts.includeNotes,
                        linkedImageItems: loaded.items,
                        context: context,
                        options: opts
                    )
                    return ReportRenderPayload(document: doc, images: loaded.images, limits: limits)
                }.value

            case .fvp(let assessment):
                let reportAthlete = athlete(assessment.ownerID)
                let allFvp = (try? await store.fvpAssessments(ownerID: assessment.ownerID, limit: 12)) ?? []
                let prevFvp = allFvp.first(where: { $0.id != assessment.id && $0.fvpProtocol == assessment.fvpProtocol && $0.recordedAt < assessment.recordedAt })
                let context = FvpReportContext(previousAssessment: prevFvp)
                let doc = ReportContentBuilder.fvpReport(
                    assessment: assessment,
                    athlete: reportAthlete,
                    language: language,
                    units: units,
                    locale: locale,
                    includeNotes: opts.includeNotes,
                    context: context,
                    options: opts
                )
                return ReportRenderPayload(document: doc, limits: limits)
            }
        }
    }

    private static func loadJumpKeyFrames(
        videoURL: URL,
        temporal: SavedTemporalAnalysis?,
        horizontal: SavedHorizontalSpatialData?,
        language: AppLanguage,
        locale: Locale
    ) async -> (items: [ReportImageItem], images: [String: UIImage]) {
        let candidateEvents: [JumpEventMark] = {
            if let temporal, !temporal.events.isEmpty {
                let sorted = temporal.events.sorted { $0.ptsUs < $1.ptsUs }
                if sorted.count <= 3 { return sorted }
                let priority: [JumpEventKind] = [.initialContact, .movementStart, .takeoff, .landing]
                var picked: [JumpEventMark] = []
                for kind in priority where picked.count < 3 {
                    if let hit = sorted.first(where: { $0.kind == kind }) {
                        picked.append(hit)
                    }
                }
                return picked.sorted { $0.ptsUs < $1.ptsUs }
            }
            if let horizontal, !horizontal.marks.isEmpty {
                return horizontal.marks.sorted { $0.ptsUs < $1.ptsUs }.prefix(2).map { mark in
                    JumpEventMark(
                        kind: mark.type == .startPoint ? .takeoff : .landing,
                        frameIndex: mark.frameIndex,
                        ptsUs: mark.ptsUs,
                        previousPtsUs: nil,
                        nextPtsUs: nil
                    )
                }
            }
            return []
        }()
        guard !candidateEvents.isEmpty else { return ([], [:]) }
        let photos = await JumpShareKeyPhotoLoader.loadEventPhotos(
            videoURL: videoURL,
            events: candidateEvents,
            maximumPixelDimension: 720
        )
        guard !photos.isEmpty else { return ([], [:]) }
        let originPts = photos.first?.mark.ptsUs ?? 0
        var items: [ReportImageItem] = []
        var images: [String: UIImage] = [:]
        for photo in photos {
            let key = "jump-frame-\(photo.mark.kind.rawValue)-\(photo.mark.frameIndex)"
            let deltaMs = Double(photo.mark.ptsUs - originPts) / 1000.0
            let relText = deltaMs == 0 ? "0 ms" : "+\(deltaMs.formatted(.number.precision(.fractionLength(0)).locale(locale))) ms"
            let title: String = {
                switch photo.mark.kind {
                case .movementStart: return AppText.string("jumps.event.movementStart", language: language)
                case .initialContact: return AppText.string("jumps.event.initialContact", language: language)
                case .takeoff: return AppText.string("jumps.event.takeoff", language: language)
                case .landing: return AppText.string("jumps.event.landing", language: language)
                }
            }()
            let w = max(1, Double(photo.image.size.width))
            let h = max(1, Double(photo.image.size.height))
            items.append(ReportImageItem(
                imageID: key,
                caption: title,
                subtitle: "#\(photo.mark.frameIndex + 1) · \(relText)",
                aspectRatio: w / h
            ))
            images[key] = photo.image
        }
        return (items, images)
    }

    private static func buildMeasurementContext(
        store: SQLiteStore,
        measurement: SavedMeasurement,
        temporal: SavedTemporalAnalysis?,
        keyFrameItems: [ReportImageItem],
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale
    ) async -> MeasurementReportContext? {
        guard let currMetric = ProtocolPresentation.primaryMetric(in: measurement.metrics, protocolKey: measurement.protocolKey),
              currMetric.value.isFinite, currMetric.value > 0 else {
            return nil
        }

        // Compute ±1-frame sensitivity and estimated FPS from temporal analysis.
        let sensitivity: TemporalSensitivityResult? = {
            guard let temporal, let ownerID = measurement.ownerID else { return nil }
            let draft = TemporalJumpDraft(
                sessionKey: measurement.sessionKey,
                ownerID: ownerID,
                protocolKey: measurement.protocolKey,
                side: measurement.side,
                dropHeightCm: measurement.dropHeightCm,
                recordedAt: measurement.recordedAt,
                notes: measurement.notes,
                source: temporal.source,
                sourceFrameCount: temporal.sourceFrameCount,
                sourceOriginUs: temporal.sourceOriginUs,
                temporalState: temporal.temporalState,
                events: temporal.events
            )
            return JumpTemporalSensitivity.compute(draft: draft)
        }()

        let detectedFps: Int? = {
            guard let temporal else { return nil }
            let deltas: [Int64] = temporal.events.flatMap { ev -> [Int64] in
                var list: [Int64] = []
                if let prev = ev.previousPtsUs, ev.ptsUs > prev { list.append(ev.ptsUs - prev) }
                if let next = ev.nextPtsUs, next > ev.ptsUs { list.append(next - ev.ptsUs) }
                return list
            }.sorted()
            guard !deltas.isEmpty else { return nil }
            let median = deltas[deltas.count / 2]
            guard median > 0 else { return nil }
            return Int((1_000_000.0 / Double(median)).rounded())
        }()

        let loadedHistory: [SavedMeasurement]
        let authoritativePriorBest: JumpPriorBest?
        if let ownerID = measurement.ownerID {
            loadedHistory = (try? await store.history(ownerID: ownerID, limit: 150))?.items ?? []
            do {
                let best = try await store.previousEligiblePrimaryBest(
                    ownerID: ownerID,
                    protocolKey: measurement.protocolKey,
                    side: measurement.side,
                    dropHeightCm: measurement.dropHeightCm,
                    beforeDate: measurement.recordedAt,
                    beforeID: measurement.id
                )
                authoritativePriorBest = best.map(JumpPriorBest.value) ?? .noPriorRecord
            } catch {
                authoritativePriorBest = nil
            }
        } else {
            loadedHistory = []
            authoritativePriorBest = nil
        }

        let insights = JumpResultInsights.make(
            protocolKey: measurement.protocolKey,
            side: measurement.side,
            dropHeightCm: measurement.dropHeightCm,
            metrics: measurement.metrics,
            recordedAt: measurement.recordedAt,
            currentMeasurementID: measurement.id,
            isDemo: false,
            athleteHistory: measurement.ownerID != nil ? loadedHistory : nil,
            authoritativePriorBest: authoritativePriorBest,
            sensitivity: sensitivity
        )

        let uncertaintyText: String? = insights?.primaryUncertaintyHalfSpan.flatMap { span in
            guard let met = try? SavedMetric(key: currMetric.key, unit: currMetric.unit, value: span, ordinal: 0) else { return nil }
            return "±\(formattedMetricParts(met, units: units, locale: locale).combined)"
        }

        // Strict comparable history (isolating protocol, side, and exact Drop Jump height).
        let comparable = loadedHistory.compactMap { row -> (id: UUID, date: Date, val: Double)? in
            guard row.protocolKey == measurement.protocolKey else { return nil }
            if measurement.protocolKey == .unilateral {
                guard let side = measurement.side, row.side == side else { return nil }
            }
            if measurement.protocolKey == .dropJump {
                guard let drop = measurement.dropHeightCm, let rowDrop = row.dropHeightCm,
                      abs(rowDrop - drop) <= 1e-6 else { return nil }
            }
            guard let met = ProtocolPresentation.primaryMetric(in: row.metrics, protocolKey: row.protocolKey),
                  met.key.uppercased() == currMetric.key.uppercased(),
                  met.unit == currMetric.unit,
                  met.value.isFinite, met.value > 0 else { return nil }
            return (row.id, row.recordedAt, met.value)
        }.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let prior = comparable.filter { item in
            guard item.id != measurement.id else { return false }
            if item.date != measurement.recordedAt {
                return item.date < measurement.recordedAt
            }
            return item.id.uuidString < measurement.id.uuidString
        }
        let priorBest: Double? = {
            if let authoritativePriorBest {
                switch authoritativePriorBest {
                case .noPriorRecord: return nil
                case .value(let val): return val
                }
            }
            return prior.map(\.val).max()
        }()
        // Strict new PR: exceeds every earlier eligible row; ties and first records are distinct.
        let isPR = priorBest.map { currMetric.value > $0 + 1e-6 } ?? false
        let isTiedPR = priorBest.map { abs(currMetric.value - $0) <= 1e-6 } ?? false
        let deltaFromBestText: String? = {
            guard !isPR, !isTiedPR, let priorBest, currMetric.value < priorBest - 1e-6 else { return nil }
            let diff = currMetric.value - priorBest
            guard let met = try? SavedMetric(key: currMetric.key, unit: currMetric.unit, value: diff, ordinal: 0) else { return nil }
            return formattedMetricParts(met, units: units, locale: locale).combined
        }()
        let deltaPercentVsPrevious: Double? = {
            guard let prev = prior.last(where: { $0.date <= measurement.recordedAt }), prev.val > 1e-6 else { return nil }
            return (currMetric.value - prev.val) / prev.val * 100.0
        }()
        let cutoff = measurement.recordedAt.addingTimeInterval(-30 * 86_400)
        let recent30 = prior.filter { $0.date >= cutoff && $0.date <= measurement.recordedAt }.map(\.val)
        let mean30: Double? = recent30.isEmpty ? nil : (recent30.reduce(0, +) / Double(recent30.count))
        let deltaPctMean: Double? = mean30.flatMap { $0 > 1e-6 ? ((currMetric.value - $0) / $0 * 100.0) : nil }

        // Last 10 comparable jumps including current jump for the trend chart.
        let trendSlice: [(date: Date, value: Double)] = {
            var list = comparable.map { (date: $0.date, value: $0.val) }
            if !comparable.contains(where: { $0.id == measurement.id }) {
                list.append((measurement.recordedAt, currMetric.value))
                list.sort { $0.date < $1.date }
            }
            return Array(list.suffix(10))
        }()
        let trendMean: Double? = trendSlice.isEmpty ? nil : (trendSlice.reduce(0.0) { $0 + $1.value } / Double(trendSlice.count))

        var oppPair: (leftValue: Double, rightValue: Double, leftText: String, rightText: String, asymmetryPercent: Double, dominantSideLabel: String?)?
        if measurement.protocolKey == .unilateral,
           let ownerID = measurement.ownerID,
           let group = BilateralComparisonGrouper.latestCompleteGroup(measurements: loadedHistory, athleteID: ownerID),
           let best = group.best {
            let lStr: String
            if let lm = try? SavedMetric(key: group.metricKey, unit: group.unit, value: best.leftValue, ordinal: 0) {
                lStr = formattedMetricParts(lm, units: units, locale: locale).combined
            } else {
                lStr = best.leftValue.formatted(.number.precision(.fractionLength(1)).locale(locale))
            }
            let rStr: String
            if let rm = try? SavedMetric(key: group.metricKey, unit: group.unit, value: best.rightValue, ordinal: 0) {
                rStr = formattedMetricParts(rm, units: units, locale: locale).combined
            } else {
                rStr = best.rightValue.formatted(.number.precision(.fractionLength(1)).locale(locale))
            }
            let domLabel: String? = {
                switch best.higherSide {
                case .left: return AppText.string("jumps.setup.left", language: language)
                case .right: return AppText.string("jumps.setup.right", language: language)
                case nil: return nil
                }
            }()
            oppPair = (best.leftValue, best.rightValue, lStr, rStr, best.asymmetryPercent, domLabel)
        }

        let isFirstRecord = authoritativePriorBest == .noPriorRecord

        return MeasurementReportContext(
            isPersonalRecord: isPR,
            isTiedRecord: isTiedPR,
            isFirstRecord: isFirstRecord,
            deltaPercentVsPrevious: deltaPercentVsPrevious,
            recent30DayMean: mean30,
            deltaPercentVsMean: deltaPctMean,
            deltaFromBestText: deltaFromBestText,
            uncertaintyText: uncertaintyText,
            detectedFps: detectedFps,
            trendPoints: trendSlice,
            trendMean: trendMean,
            oppositeSide: oppPair,
            keyFrameItems: keyFrameItems
        )
    }

    private static func buildEncoderContext(
        store: SQLiteStore,
        session: SavedEncoderSession
    ) async -> EncoderReportContext? {
        guard let ownerID = session.ownerID, let currBest = session.bestMcv, currBest > 1e-6 else { return nil }
        let all = (try? await store.encoderSessions(ownerID: ownerID, limit: 40, includeTraces: false)) ?? []
        let prev = all.first(where: {
            $0.sessionKey != session.sessionKey
                && $0.exercise == session.exercise
                && abs($0.loadKg - session.loadKg) <= 0.25
                && $0.recordedAt < session.recordedAt
                && ($0.bestMcv ?? 0) > 1e-6
        })
        guard let prevBest = prev?.bestMcv, prevBest > 1e-6 else { return nil }
        return EncoderReportContext(
            previousBestMcvAtSimilarLoad: prevBest,
            deltaPercentVsPrevious: (currBest - prevBest) / prevBest * 100.0
        )
    }
}

// MARK: - Coach PDF Report Sheets (Testing Session, Comparison, Group)

struct TestingSessionReportSheet: View {
    @ObservedObject var state: AppState
    let session: TestingSession
    let analytics: TestingSessionAnalytics

    var body: some View {
        let language = state.preferences.language
        let units = state.preferences.units
        let locale = state.preferences.effectiveLocale
        let targetSession = session
        let targetAnalytics = analytics
        let initialOptions = ReportExportOptions.makeDefault(from: state.preferences, includeNotes: false)

        UnifiedReportPreviewSheet(
            title: AppText.string("report.title.testing", language: language),
            stem: "testing-session-report",
            capabilities: .testing,
            initialOptions: initialOptions,
            language: language,
            locale: locale,
            colorblindMode: state.preferences.colorblindMode
        ) { opts, _ in
            let doc = ReportContentBuilder.testingSessionReport(
                session: targetSession,
                analytics: targetAnalytics,
                language: language,
                units: units,
                locale: locale,
                options: opts
            )
            return ReportRenderPayload(document: doc)
        }
    }
}

struct ComparisonReportSheet: View {
    @ObservedObject var state: AppState
    let series: ComparisonSeries
    let seriesTitle: String
    let periodLabel: String
    let sortLabel: String
    let rows: [AthleteComparisonRow]
    let trendSeries: [(athleteName: String, points: [(date: Date, value: Double)])]

    var body: some View {
        let language = state.preferences.language
        let units = state.preferences.units
        let locale = state.preferences.effectiveLocale
        let targetSeries = series
        let title = seriesTitle
        let period = periodLabel
        let sort = sortLabel
        let capturedRows = rows
        let capturedTrends = trendSeries
        let initialOptions = ReportExportOptions.makeDefault(from: state.preferences, includeNotes: false)

        UnifiedReportPreviewSheet(
            title: AppText.string("report.title.comparison", language: language),
            stem: "comparison-report",
            capabilities: .sessionMinimal,
            initialOptions: initialOptions,
            language: language,
            locale: locale,
            colorblindMode: state.preferences.colorblindMode
        ) { opts, _ in
            let uLabel = ComparisonValueFormatter.unitLabel(for: targetSeries, units: units, locale: locale)
            let doc = ReportContentBuilder.comparisonReport(
                seriesTitle: title,
                periodLabel: period,
                sortLabel: sort,
                rows: capturedRows,
                trendSeries: capturedTrends,
                unitLabel: uLabel,
                numericValue: { ComparisonValueFormatter.numericDisplayValue($0, series: targetSeries, units: units) },
                formatValue: { ComparisonValueFormatter.format($0, series: targetSeries, units: units, locale: locale) },
                language: language,
                locale: locale,
                options: opts
            )
            return ReportRenderPayload(document: doc)
        }
    }
}

struct GroupReportSheet: View {
    @ObservedObject var state: AppState
    let group: AthleteGroup

    var body: some View {
        let language = state.preferences.language
        let units = state.preferences.units
        let locale = state.preferences.effectiveLocale
        let store = state.store
        let targetGroup = group
        let initialOptions = ReportExportOptions.makeDefault(from: state.preferences, includeNotes: false)

        UnifiedReportPreviewSheet(
            title: AppText.string("report.title.group", language: language),
            stem: "group-report",
            capabilities: .sessionMinimal,
            initialOptions: initialOptions,
            language: language,
            locale: locale,
            colorblindMode: state.preferences.colorblindMode
        ) { opts, now in
            guard let store else { throw ReportError.empty }
            let members = try await store.groupMembers(groupID: targetGroup.id, includeArchived: false)
            let summaries = (try? await store.testingSessionSummaries(activeOnly: false, groupID: targetGroup.id)) ?? []

            var perMemberJumps: [UUID: [SavedMeasurement]] = [:]
            var perMemberEncs: [UUID: [SavedEncoderSession]] = [:]
            var protocolMemberCounts: [SavedProtocol: Int] = [:]

            for member in members {
                let jumps = (try? await store.history(ownerID: member.id, limit: 100))?.items ?? []
                let encs = (try? await store.encoderSessions(ownerID: member.id, limit: 25, includeTraces: false)) ?? []
                perMemberJumps[member.id] = jumps
                perMemberEncs[member.id] = encs
                let memberProtocols = Set(jumps.filter { $0.protocolKey != .asymmetry }.map(\.protocolKey))
                for p in memberProtocols { protocolMemberCounts[p, default: 0] += 1 }
            }

            // Pick the dominant comparable jump protocol shared by the most members.
            let priority: [SavedProtocol] = [.cmj, .sj, .abalakov, .dropJump, .horizontal, .unilateral]
            let dominantProto: SavedProtocol? = protocolMemberCounts.max { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value < rhs.value }
                let li = priority.firstIndex(of: lhs.key) ?? priority.count
                let ri = priority.firstIndex(of: rhs.key) ?? priority.count
                if li != ri { return li > ri }
                return lhs.key.rawValue > rhs.key.rawValue
            }?.key
            let dominantLabel = dominantProto.map { AppText.string("protocol.\($0.rawValue)", language: language) }

            let memberRows: [GroupReportMemberSummary] = members.map { member in
                let jumps = perMemberJumps[member.id] ?? []
                let encs = perMemberEncs[member.id] ?? []

                var domVal: Double?
                var domText: String?
                if let dominantProto,
                   let bestDom = jumps
                    .filter({ $0.protocolKey == dominantProto })
                    .compactMap({ m -> (SavedMetric, Double)? in
                        guard let met = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey),
                              met.value.isFinite, met.value > 0 else { return nil }
                        return (met, met.value)
                    })
                    .max(by: { $0.1 < $1.1 })?.0 {
                    domVal = {
                        switch bestDom.unit.uppercased() {
                        case "CENTIMETER": return MeasurementPresentation.shortLength(bestDom.value, as: units.shortLength)
                        case "METER": return MeasurementPresentation.horizontalDistance(bestDom.value, as: units.horizontalDistance)
                        case "MILLISECOND": return MeasurementPresentation.timing(bestDom.value, as: units.timing)
                        case "METER_PER_SECOND": return MeasurementPresentation.speed(bestDom.value, as: units.speed)
                        default: return bestDom.value
                        }
                    }()
                    domText = formattedMetricParts(bestDom, units: units, locale: locale).combined
                }

                // If athlete lacks the dominant protocol, show their best available WITH explicit protocol name.
                let fallbackText: String? = {
                    guard domText == nil else { return nil }
                    for p in priority {
                        if let met = jumps
                            .filter({ $0.protocolKey == p })
                            .compactMap({ ProtocolPresentation.primaryMetric(in: $0.metrics, protocolKey: $0.protocolKey) })
                            .filter({ $0.value.isFinite && $0.value > 0 })
                            .max(by: { $0.value < $1.value }) {
                            let pShort = AppText.string("protocol.\(p.rawValue)", language: language)
                            return "\(pShort) · \(formattedMetricParts(met, units: units, locale: locale).combined)"
                        }
                    }
                    return nil
                }()

                // Encoder: always include exercise and load alongside MCV so values are comparable!
                let encText: String? = {
                    guard let latestBest = encs
                        .filter({ ($0.bestMcv ?? 0) > 0 })
                        .max(by: {
                            if $0.recordedAt != $1.recordedAt { return $0.recordedAt < $1.recordedAt }
                            return ($0.bestMcv ?? 0) < ($1.bestMcv ?? 0)
                        }),
                          let mcv = latestBest.bestMcv else { return nil }
                    let ex = AppText.string("encoder.exercise.\(latestBest.exercise.rawValue.lowercased())", language: language)
                    let load = EncoderParse.formatLoad(latestBest.loadKg, units: units, locale: locale)
                    let speed = formattedMetricParts(
                        value: MeasurementPresentation.speed(mcv, as: units.speed),
                        unit: units.speed == .feetPerSecond ? "ft/s" : "m/s",
                        locale: locale
                    ).combined
                    return "\(ex) \(load) · \(speed)"
                }()

                let asym = BilateralComparisonGrouper.latestCompleteGroup(measurements: jumps, athleteID: member.id)?.best?.asymmetryPercent
                let lastAct = ([jumps.map(\.recordedAt).max(), encs.map(\.recordedAt).max()].compactMap { $0 }).max()

                return GroupReportMemberSummary(
                    athlete: member,
                    dominantJumpValue: domVal,
                    dominantJumpText: domText,
                    fallbackJumpText: fallbackText,
                    encoderText: encText,
                    asymmetryPercent: asym,
                    lastActivityDate: lastAct
                )
            }

            let doc = ReportContentBuilder.groupReport(
                group: targetGroup,
                memberRows: memberRows,
                dominantProtocolLabel: dominantLabel,
                recentTestingSessions: summaries,
                language: language,
                locale: locale,
                now: now,
                options: opts
            )
            return ReportRenderPayload(document: doc)
        }
    }
}
#endif
