#if os(iOS)
import SwiftUI
import OpenJumpCore

/// P2-8 custom angle template manager: list active/archived templates, create,
/// edit, archive/restore, and delete only unreferenced templates. Reached from
/// the Angle Studio template picker.
struct AngleTemplatesView: View {
    @ObservedObject var state: AppState
    /// Called after the store changed so the editor can refresh its catalogue.
    var isPushed: Bool = false
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor

    @State private var templates: [AngleCustomTemplate] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var route: FormRoute?
    @State private var busyID: UUID?

    private var language: AppLanguage { state.preferences.language }
    private var active: [AngleCustomTemplate] { templates.filter { $0.archivedAt == nil } }
    private var archived: [AngleCustomTemplate] { templates.filter { $0.archivedAt != nil } }

    private enum FormRoute: Identifiable {
        case create
        case edit(AngleCustomTemplate)
        var id: String {
            switch self {
            case .create: return "create"
            case .edit(let template): return template.id.uuidString
            }
        }
    }

    var body: some View {
        if isPushed {
            templatesContent
        } else {
            NavigationStack {
                templatesContent
            }
        }
    }

    private var templatesContent: some View {
            Group {
                if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("angles.templates.loading")
                } else if loadFailed {
                    VStack(spacing: OpenJumpSpacing.md) {
                        Text(AppText.string("angles.templates.errorOther", language: language))
                            .foregroundStyle(theme.onSurfaceVariant)
                        Button(AppText.string("common.retry", language: language)) {
                            Task { await load() }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("angles.templates.retry")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if templates.isEmpty {
                            Section {
                                Text(AppText.string("angles.templates.empty", language: language))
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .accessibilityIdentifier("angles.templates.empty")
                            } footer: {
                                Text(AppText.string("angles.templates.notice", language: language))
                                    .font(.caption)
                            }
                        } else {
                            if !active.isEmpty {
                                Section(AppText.string("angles.templates.active", language: language)) {
                                    ForEach(active) { template in
                                        row(template)
                                            .swipeActions(edge: .trailing) {
                                                Button {
                                                    Task { await setArchived(template, archived: true) }
                                                } label: {
                                                    Label(AppText.string("angles.templates.archive", language: language), systemImage: "archivebox")
                                                }
                                                .tint(.orange)
                                            }
                                    }
                                }
                            }
                            if !archived.isEmpty {
                                Section(AppText.string("angles.templates.archived", language: language)) {
                                    ForEach(archived) { template in
                                        row(template)
                                            .swipeActions(edge: .trailing) {
                                                Button {
                                                    Task { await setArchived(template, archived: false) }
                                                } label: {
                                                    Label(AppText.string("angles.templates.restore", language: language), systemImage: "arrow.uturn.backward")
                                                }
                                                .tint(accentColor)
                                            }
                                    }
                                }
                            }
                            Section {
                                EmptyView()
                            } footer: {
                                Text(AppText.string("angles.templates.notice", language: language))
                                    .font(.caption)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .background(theme.background.ignoresSafeArea())
                    .accessibilityIdentifier("angles.templates.list")
                }
            }
            .openJumpNavigationBar(title: AppText.string("angles.templates.title", language: language))
            .toolbar {
                if !isPushed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppText.string("common.close", language: language)) { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        route = .create
                    } label: {
                        Label(AppText.string("angles.templates.new", language: language), systemImage: "plus")
                    }
                    .accessibilityIdentifier("angles.templates.add")
                }
            }
            .task { await load() }
            .sheet(item: $route) { route in
                switch route {
                case .create:
                    AngleTemplateFormView(state: state, mode: .create) {
                        onChanged()
                        Task { await load() }
                    }
                case .edit(let template):
                    AngleTemplateFormView(state: state, mode: .edit(template)) {
                        onChanged()
                        Task { await load() }
                    }
                }
            }
    }

    private func row(_ template: AngleCustomTemplate) -> some View {
        Button {
            route = .edit(template)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Text(verbatim: template.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(2)
                    if template.archivedAt != nil {
                        Text(AppText.string("angles.templates.archived", language: language))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(theme.surfaceContainerHigh, in: Capsule())
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                let baseTitle = AppText.string(
                    (template.baseTemplate ?? .free).titleKey, language: language
                )
                let presetTitle = AppText.string(template.defaultPreset.titleKey, language: language)
                Text("\(baseTitle) · \(presetTitle)")
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyID != nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("angles.templates.row.\(template.id.uuidString)")
    }

    private func load() async {
        guard let store = state.store else {
            loading = false
            loadFailed = true
            return
        }
        if templates.isEmpty { loading = true }
        loadFailed = false
        do {
            let loaded = try await store.angleTemplates(includeArchived: true)
            templates = loaded
            loading = false
        } catch {
            loading = false
            loadFailed = true
        }
    }

    private func setArchived(_ template: AngleCustomTemplate, archived: Bool) async {
        guard let store = state.store, busyID == nil else { return }
        busyID = template.id
        defer { busyID = nil }
        do {
            _ = try await store.setAngleTemplateArchived(id: template.id, archived: archived)
            state.historyDidCommit()
            onChanged()
            await load()
        } catch {
            loadFailed = true
        }
    }
}

/// Create/edit form with explicit validation and archive/delete actions for
/// existing templates. Blank optional fields inherit the base localized guide.
struct AngleTemplateFormView: View {
    enum Mode {
        case create
        case edit(AngleCustomTemplate)
    }

    private enum Field: Hashable { case name, a, b, c, setup }

    @ObservedObject var state: AppState
    let mode: Mode
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme

    @State private var name: String
    @State private var baseTemplate: AnglePlacementTemplate
    @State private var landmarkA: String
    @State private var landmarkB: String
    @State private var landmarkC: String
    @State private var setupNote: String
    @State private var defaultPreset: AngleClinicalPreset
    @State private var archivedAt: Date?
    @State private var busy = false
    @State private var errorText: String?
    @State private var noticeText: String?
    @State private var confirmDelete = false
    @FocusState private var focus: Field?

    private var language: AppLanguage { state.preferences.language }

    private var existing: AngleCustomTemplate? {
        if case .edit(let template) = mode { return template }
        return nil
    }

    private var titleKey: String {
        existing == nil ? "angles.templates.new" : "angles.templates.edit"
    }

    init(state: AppState, mode: Mode, onChanged: @escaping () -> Void) {
        self.state = state
        self.mode = mode
        self.onChanged = onChanged
        switch mode {
        case .create:
            _name = State(initialValue: "")
            _baseTemplate = State(initialValue: .free)
            _landmarkA = State(initialValue: "")
            _landmarkB = State(initialValue: "")
            _landmarkC = State(initialValue: "")
            _setupNote = State(initialValue: "")
            _defaultPreset = State(initialValue: .direct)
            _archivedAt = State(initialValue: nil)
        case .edit(let template):
            _name = State(initialValue: template.name)
            _baseTemplate = State(initialValue: template.baseTemplate ?? .free)
            _landmarkA = State(initialValue: template.landmarkA ?? "")
            _landmarkB = State(initialValue: template.landmarkB ?? "")
            _landmarkC = State(initialValue: template.landmarkC ?? "")
            _setupNote = State(initialValue: template.setupNote ?? "")
            _defaultPreset = State(initialValue: template.defaultPreset)
            _archivedAt = State(initialValue: template.archivedAt)
        }
    }

    private var baseGuide: AnglePlacementGuide? { baseTemplate.guide }

    private func baseText(_ key: String?) -> String? {
        key.map { AppText.string($0, language: language) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "",
                        text: $name,
                        prompt: Text(AppText.string("angles.templates.name", language: language))
                            .foregroundColor(theme.onSurfaceVariant)
                    )
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .focused($focus, equals: .name)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.next)
                        .onSubmit { focus = .a }
                        .accessibilityIdentifier("angles.templates.field.name")
                } footer: {
                    if let errorText {
                        Text(verbatim: errorText)
                            .foregroundStyle(theme.error)
                            .accessibilityIdentifier("angles.templates.error")
                    }
                }
                .listRowBackground(theme.surfaceContainerLow)

                Section {
                    Picker(AppText.string("angles.templates.base", language: language), selection: $baseTemplate) {
                        ForEach(AnglePlacementTemplate.allCases, id: \.self) { item in
                            Text(AppText.string(item.titleKey, language: language)).tag(item)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("angles.templates.field.base")
                    Picker(AppText.string("angles.templates.defaultPreset", language: language), selection: $defaultPreset) {
                        ForEach(AngleClinicalPreset.allCases) { item in
                            Text(AppText.string(item.titleKey, language: language)).tag(item)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("angles.templates.field.preset")
                }
                .listRowBackground(theme.surfaceContainerLow)

                Section {
                    landmarkField(.a, labelKey: "angles.templates.landmarkA", text: $landmarkA,
                                  placeholder: baseText(baseGuide?.landmarkAKey)
                                      ?? AppText.string("angles.templates.placeholderLandmark", language: language))
                    landmarkField(.b, labelKey: "angles.templates.landmarkB", text: $landmarkB,
                                  placeholder: baseText(baseGuide?.landmarkBKey)
                                      ?? AppText.string("angles.templates.placeholderLandmark", language: language))
                    landmarkField(.c, labelKey: "angles.templates.landmarkC", text: $landmarkC,
                                  placeholder: baseText(baseGuide?.landmarkCKey)
                                      ?? AppText.string("angles.templates.placeholderLandmark", language: language))
                } header: {
                    Text(AppText.string("angles.templates.base", language: language))
                }
                .listRowBackground(theme.surfaceContainerLow)

                Section {
                    TextField(
                        "",
                        text: $setupNote,
                        prompt: Text(AppText.string("angles.templates.setupNote", language: language))
                            .foregroundColor(theme.onSurfaceVariant),
                        axis: .vertical
                    )
                    .lineLimit(2...5)
                    .foregroundStyle(theme.onSurface)
                    .tint(theme.primary)
                    .focused($focus, equals: .setup)
                    .accessibilityIdentifier("angles.templates.field.setup")
                } header: {
                    Text(AppText.string("angles.templates.setupNote", language: language))
                } footer: {
                    Text(placeholderSetup)
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                .listRowBackground(theme.surfaceContainerLow)

                if let existing {
                    Section {
                        Button {
                            Task { await setArchived(!(archivedAt != nil), id: existing.id) }
                        } label: {
                            Label(
                                AppText.string(
                                    archivedAt == nil ? "angles.templates.archive" : "angles.templates.restore",
                                    language: language
                                ),
                                systemImage: archivedAt == nil ? "archivebox" : "arrow.uturn.backward"
                            )
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("angles.templates.archiveToggle")

                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label(AppText.string("common.delete", language: language), systemImage: "trash")
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("angles.templates.delete")
                    } footer: {
                        if let noticeText {
                            Text(verbatim: noticeText)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .accessibilityIdentifier("angles.templates.notice")
                        }
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                Section {
                    EmptyView()
                } footer: {
                    Text(AppText.string("angles.templates.notice", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .tint(theme.primary)
            .scrollDismissesKeyboard(.interactively)
            .openJumpNavigationBar(title: AppText.string(titleKey, language: language))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.cancel", language: language)) { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.save", language: language)) {
                        Task { await save() }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("angles.templates.save")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppText.string("common.done", language: language)) { focus = nil }
                }
            }
            .alert(
                AppText.string("angles.templates.deleteConfirm", language: language),
                isPresented: $confirmDelete
            ) {
                Button(AppText.string("common.delete", language: language), role: .destructive) {
                    Task { await delete() }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
        }
    }

    private var placeholderSetup: String {
        baseText(baseGuide?.setupKey)
            ?? AppText.string("angles.templates.placeholderSetup", language: language)
    }

    private func landmarkField(
        _ field: Field, labelKey: String, text: Binding<String>, placeholder: String
    ) -> some View {
        TextField(
            AppText.string(labelKey, language: language),
            text: text,
            prompt: Text(verbatim: placeholder).foregroundColor(theme.onSurfaceVariant)
        )
        .foregroundStyle(theme.onSurface)
        .tint(theme.primary)
        .focused($focus, equals: field)
        .submitLabel(field == .c ? .next : .next)
        .onSubmit {
            switch field {
            case .name: focus = .a
            case .a: focus = .b
            case .b: focus = .c
            case .c: focus = .setup
            case .setup: focus = nil
            }
        }
        .accessibilityIdentifier("angles.templates.field.\(field == .a ? "a" : field == .b ? "b" : "c")")
    }

    private func optionalText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func save() async {
        guard !busy, let store = state.store else {
            errorText = AppText.string("angles.templates.errorOther", language: language)
            return
        }
        busy = true
        errorText = nil
        noticeText = nil
        defer { busy = false }
        do {
            let edited = try makeTemplate()
            if existing != nil {
                _ = try await store.updateAngleTemplate(edited)
            } else {
                _ = try await store.createAngleTemplate(edited)
            }
            state.historyDidCommit()
            onChanged()
            dismiss()
        } catch {
            // Preserve a specific validation message set by makeTemplate().
            if errorText == nil {
                errorText = AppText.string("angles.templates.errorOther", language: language)
            }
        }
    }

    private func makeTemplate() throws -> AngleCustomTemplate {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.utf16.count <= AngleCustomTemplate.maxNameCodeUnits else {
            errorText = AppText.string("angles.templates.errorName", language: language)
            throw StoreError.invalidMeasurement
        }
        let setupRaw = optionalText(setupNote)
        let setupClean = setupRaw.flatMap { raw -> String? in
            guard raw.utf16.count <= AngleCustomTemplate.maxSetupNoteCodeUnits,
                  !raw.contains("\0"),
                  !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" })
            else { return nil }
            return raw
        }
        if setupRaw != nil, setupClean == nil {
            errorText = AppText.string("angles.templates.errorOther", language: language)
            throw StoreError.invalidMeasurement
        }
        let labels = [landmarkA, landmarkB, landmarkC].map(optionalText)
        for label in labels {
            guard let label else { continue }
            guard label.utf16.count <= AngleCustomTemplate.maxLandmarkCodeUnits,
                  !label.contains("\0"),
                  !label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                errorText = AppText.string("angles.templates.errorOther", language: language)
                throw StoreError.invalidMeasurement
            }
        }
        if let existing {
            // Use the form's current archive state (archive/restore actions in
            // this form mutate `archivedAt`) and preserve id/createdAt.
            return try AngleCustomTemplate(
                id: existing.id, name: trimmedName, baseTemplate: baseTemplate,
                landmarkA: labels[0], landmarkB: labels[1], landmarkC: labels[2],
                setupNote: setupClean, defaultPreset: defaultPreset,
                createdAt: existing.createdAt, updatedAt: Date(), archivedAt: archivedAt
            )
        }
        return try AngleCustomTemplate(
            name: trimmedName, baseTemplate: baseTemplate,
            landmarkA: labels[0], landmarkB: labels[1], landmarkC: labels[2],
            setupNote: setupClean, defaultPreset: defaultPreset
        )
    }

    private func setArchived(_ archived: Bool, id: UUID) async {
        guard !busy, let store = state.store else { return }
        busy = true
        errorText = nil
        noticeText = nil
        defer { busy = false }
        do {
            let updated = try await store.setAngleTemplateArchived(id: id, archived: archived)
            archivedAt = updated.archivedAt
            state.historyDidCommit()
            onChanged()
        } catch {
            errorText = AppText.string("angles.templates.errorOther", language: language)
        }
    }

    private func delete() async {
        guard !busy, let store = state.store, let existing else { return }
        busy = true
        errorText = nil
        noticeText = nil
        defer { busy = false }
        do {
            let deleted = try await store.deleteAngleTemplate(id: existing.id)
            if deleted {
                state.historyDidCommit()
                onChanged()
                dismiss()
            } else {
                noticeText = AppText.string("angles.templates.inUse", language: language)
            }
        } catch {
            errorText = AppText.string("angles.templates.errorOther", language: language)
        }
    }
}
#endif
