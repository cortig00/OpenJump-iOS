#if os(iOS)
import AVFoundation
import AVKit
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OpenJumpCore

extension JumpHomeView {
    /// Unified Saltos entry matching Android `20_jumps_catalog_top`:
    /// horizontal protocol chip strip, single hero protocol card with
    /// artwork + guide trigger, inline protocol options (side / drop height),
    /// sample video shortcut, and pinned camera/import bottom bar.
    var catalogRoot: some View {
        let selectedProtocol = requiredProtocolOptions.contains(workflow.setup.protocolKey)
            ? workflow.setup.protocolKey
            : .cmj
        let categoryKey = selectedProtocol == .dropJump ? "jumps.catalog.reactivity" : "jumps.catalog.power"
        return ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                activeTestingBanner

                // Horizontal protocol chip strip
                OpenJumpChipStrip(
                    items: requiredProtocolOptions,
                    selection: selectedProtocol,
                    label: { shortProtocolLabel(for: $0) },
                    accessibilityLabel: { AppText.string($0.titleKey, language: language) },
                    accessibilityIdentifier: { "jumps.catalog." + $0.rawValue.lowercased() },
                    isDisabled: { (state.activeTestingSessionID != nil || onSavedMeasurement != nil) && $0 != selectedProtocol }
                ) { key in
                    if workflow.savedMeasurement != nil {
                        workflow.discardResultImmediately()
                    }
                    workflow.requestProtocol(key, app: state)
                }

                // Selected Protocol Hero Card
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppText.string(categoryKey, language: language))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.primary)
                                Text(AppText.string(selectedProtocol.titleKey, language: language))
                                    .font(.title3.bold())
                                    .foregroundStyle(theme.onSurface)
                            }
                            Spacer(minLength: OpenJumpSpacing.sm)
                            Button {
                                showProtocolGuide = true
                            } label: {
                                Label(AppText.string("jumps.cta.guide", language: language), systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.primary)
                                    .padding(.horizontal, OpenJumpSpacing.sm)
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }

                        JumpSequenceArtwork(protocolKey: selectedProtocol, sideIsLeft: workflow.setup.side != "RIGHT")
                            .frame(maxHeight: 184)
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)

                        Text(AppText.string(jumpProtocolCatalogDescriptionKey(for: selectedProtocol), language: language))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Inline protocol-specific configuration
                if selectedProtocol == .unilateral {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Text(AppText.string("jumps.setup.side", language: language))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                            Picker(AppText.string("jumps.setup.side", language: language), selection: Binding(
                                get: { workflow.setup.side },
                                set: { workflow.requestSide($0, app: state) }
                            )) {
                                Text(AppText.string("jumps.setup.left", language: language)).tag("LEFT")
                                Text(AppText.string("jumps.setup.right", language: language)).tag("RIGHT")
                            }
                            .pickerStyle(.segmented)
                            .disabled(state.activeTestingSessionID != nil)
                            .accessibilityIdentifier("jumps.side")
                        }
                    }
                }

                if selectedProtocol == .dropJump {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                            HStack {
                                Text(AppText.string("jumps.setup.dropHeight", language: language))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.onSurface)
                                Spacer()
                                TextField(
                                    "",
                                    text: Binding(
                                        get: { workflow.setup.dropHeightInput },
                                        set: { workflow.requestDropHeight($0, app: state) }
                                    ),
                                    prompt: Text(workflow.dropHeightUnit).foregroundColor(theme.onSurfaceVariant)
                                )
                                .keyboardType(.decimalPad)
                                .disabled(state.activeTestingSessionID != nil)
                                .multilineTextAlignment(.trailing)
                                .font(.body.weight(.semibold).monospacedDigit())
                                .foregroundStyle(theme.onSurface)
                                .tint(theme.primary)
                                .frame(width: 96, height: 38)
                                .padding(.horizontal, OpenJumpSpacing.sm)
                                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                                        .stroke(
                                            workflow.isDropHeightMissingOrInvalid ? theme.error : theme.outlineVariant.opacity(0.75),
                                            lineWidth: workflow.isDropHeightMissingOrInvalid ? 1.5 : 1
                                        )
                                )
                                .accessibilityIdentifier("jumps.dropHeight")
                                Text(verbatim: workflow.dropHeightUnit)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            if workflow.isDropHeightMissingOrInvalid {
                                Label(
                                    AppText.string("jumps.dropHeight.requiredHint", language: language),
                                    systemImage: "exclamationmark.circle.fill"
                                )
                                .font(.caption)
                                .foregroundStyle(theme.error)
                                .accessibilityIdentifier("jumps.dropHeight.requiredHint")
                            }
                        }
                    }
                }

                if workflow.manifest == nil && state.activeTestingSessionID == nil {
                    Button {
                        startDemoCMJ()
                    } label: {
                        Label(AppText.string("jumps.cta.trySample", language: language), systemImage: "figure.run")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(workflow.isBusy || workflow.isSaving)
                    .accessibilityIdentifier("jumps.demoCMJCard")
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            OpenJumpBottomBar {
                if !stagingActive, let key = workflow.errorKey {
                    Text(AppText.string(key, language: language))
                        .font(.footnote).foregroundStyle(theme.error)
                        .accessibilityAddTraits(.updatesFrequently)
                }

                let dropHeightBlocked = selectedProtocol == .dropJump && workflow.isDropHeightMissingOrInvalid
                OpenJumpPrimaryButton(
                    title: AppText.string("jumps.cta.record", language: language),
                    systemImage: "video.fill", disabled: workflow.isBusy || dropHeightBlocked
                ) {
                    pushRoute(.camera)
                }
                .accessibilityIdentifier("jumps.cta.record")

                HStack(spacing: OpenJumpSpacing.sm) {
                    let photoLabel = OpenJumpPillLabel(title: AppText.string("jumps.import.photos", language: language), systemImage: "photo.on.rectangle")
                    PhotosPicker(selection: $selectedPhoto, matching: .videos, preferredItemEncoding: .current, photoLibrary: .shared()) {
                        photoLabel
                    }
                    .accessibilityLabel(AppText.string("jumps.import.photos", language: language))
                    .accessibilityIdentifier("jumps.cta.import")

                    Button { showFileImporter = true } label: {
                        OpenJumpPillLabel(title: AppText.string("jumps.import.files", language: language), systemImage: "folder")
                    }
                    .accessibilityLabel(AppText.string("jumps.import.files", language: language))
                    .accessibilityIdentifier("jumps.import.files")
                }
                .buttonStyle(.plain)
                .disabled(workflow.isBusy || dropHeightBlocked)
            }
        }
        .overlay {
            if stagingActive {
                VideoImportOverlay(
                    title: AppText.string("jumps.import.busy", language: language),
                    progress: workflow.isImporting ? workflow.importProgress : nil,
                    language: language,
                    accessibilityIdentifier: "jumps.import.progress",
                    onCancel: workflow.isSaving ? nil : { workflow.cancelActiveImport() }
                )
            }
        }
        .sheet(isPresented: $showProtocolGuide) {
            protocolGuideSheet(for: selectedProtocol)
        }
    }

    func shortProtocolLabel(for key: SavedProtocol) -> String {
        switch key {
        case .cmj: return "CMJ"
        case .sj: return "Squat Jump"
        case .abalakov: return "Abalakov"
        case .unilateral: return AppText.string("protocol.UNILATERAL", language: language)
        case .dropJump: return "Drop Jump"
        default: return AppText.string(key.titleKey, language: language)
        }
    }

    /// Full protocol guide mirroring Android `JumpAllProtocolsGuideSheet`:
    /// browsable across all protocols without leaving the sheet.
    func protocolGuideSheet(for protocolKey: SavedProtocol) -> some View {
        JumpAllProtocolsGuideSheetView(
            initialProtocol: protocolKey,
            selectedSide: workflow.setup.side,
            markMovementStart: workflow.marksMovementStart,
            language: language)
    }

    /// Compact header: the full title/subtitle stays pre-video, while the
    /// indexed analysis keeps a small title so the viewport never duplicates
    /// a huge header above the video.
    var activeAthleteForHeader: Athlete? {
        guard let id = state.preferences.resolvedActiveAthleteID(in: state.athletes) else { return nil }
        return state.athletes.first(where: { $0.id == id && $0.archivedAt == nil })
    }

    /// Offline CMJ demo (Slice 7C): feeds the bundled sample URL directly
    /// through the standard import pipeline (`JumpVideoImporter.importFile`
    /// via `requestFile`) so the importer manages the staged copy lifecycle.
    /// The example stays bound to its source and cannot enter the athlete history.
    func startDemoCMJ() {
        guard state.activeTestingSessionID == nil else { return }
        guard let rawURL = AppResources.rawURL(named: "demo_cmj_sample", extension: "mp4") else {
            workflow.reportVideoImportFailure()
            return
        }
        if workflow.video == nil {
            workflow.requestProtocol(.cmj, app: state)
        }
        workflow.requestFile(rawURL, app: state, isDemo: true)
    }
}
#endif
