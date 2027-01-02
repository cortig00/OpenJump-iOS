#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

/// Unified encoder share studio (Android `ResultShareStudioSheet` parity):
/// Image (PNG) and Video (MP4) tabs. The image tab keeps the existing
/// EncoderShareCardRenderer output with a light/dark theme picker; the video
/// tab embeds the shared video export studio.
struct EncoderShareSheet: View {
    let analysis: EncoderAnalysis
    let athleteName: String?
    let date: Date?
    let videoContext: VideoExportContext?
    let language: AppLanguage
    let locale: Locale
    let colorblindMode: Bool
    let units: UnitProfile
    @Binding var mode: VideoExportMode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openJumpTheme) private var theme
    @State private var format: ShareCardFormat = .post4x5
    @State private var lightTheme = true
    @State private var didAppear = false
    @State private var videoBusy = false
    @State private var renderedImage: UIImage?
    @State private var sharedFile: ShareCardSheet.SharedPNGFile?
    @State private var sharedTempURL: URL?

    init(
        analysis: EncoderAnalysis,
        athleteName: String?,
        date: Date? = nil,
        videoContext: VideoExportContext?,
        language: AppLanguage,
        locale: Locale,
        colorblindMode: Bool,
        units: UnitProfile = .metric,
        mode: Binding<VideoExportMode>
    ) {
        self.analysis = analysis
        self.athleteName = athleteName
        self.date = date
        self.videoContext = videoContext
        self.language = language
        self.locale = locale
        self.colorblindMode = colorblindMode
        self.units = units
        self._mode = mode
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if videoContext != nil {
                    Picker("", selection: $mode) {
                        Text(AppText.string("share.tab.image", language: language)).tag(VideoExportMode.image)
                        Text(AppText.string("share.tab.video", language: language)).tag(VideoExportMode.video)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .disabled(videoBusy)
                    .accessibilityIdentifier("share.mode")
                }
                if mode == .video, let videoContext {
                    ScrollView {
                        VideoExportStudioSection(
                            language: language,
                            locale: locale,
                            colorblindMode: colorblindMode,
                            context: videoContext,
                            lightTheme: $lightTheme,
                            onBusyChange: { videoBusy = $0 }
                        )
                        .padding()
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    imageContent
                }
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string(
                mode == .video ? "videoExport.title" : "share.title",
                language: language
            ))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .disabled(videoBusy)
                        .accessibilityIdentifier("share.close")
                }
            }
            .interactiveDismissDisabled(videoBusy || sharedFile != nil)
            .onAppear {
                if !didAppear {
                    lightTheme = colorScheme != .dark
                    didAppear = true
                    updatePreview()
                }
            }
            .onDisappear {
                cleanupShareTempFile()
            }
            .onChange(of: format) { _ in updatePreview() }
            .onChange(of: lightTheme) { _ in updatePreview() }
            .onChange(of: colorblindMode) { _ in updatePreview() }
            .sheet(item: $sharedFile, onDismiss: { cleanupShareTempFile() }) { file in
                ShareActivityView(items: [file.url])
            }
        }
    }

    private var imageContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let renderedImage {
                    HStack {
                        Spacer(minLength: 0)
                        Image(uiImage: renderedImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                            .accessibilityLabel(AppText.string("share.title", language: language))
                            .accessibilityIdentifier("encoder.share.preview")
                        Spacer(minLength: 0)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 180)
                }
                Picker(AppText.string("share.format", language: language), selection: $format) {
                    ForEach(ShareCardFormat.allCases) { item in
                        Text(verbatim: item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("encoder.share.format")
                Picker(AppText.string("share.theme", language: language), selection: $lightTheme) {
                    Text(AppText.string("settings.light", language: language)).tag(true)
                    Text(AppText.string("settings.dark", language: language)).tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("encoder.share.theme")
                Button {
                    exportAndSharePNG()
                } label: {
                    Label(AppText.string("share.exportPNG", language: language), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.primary)
                .foregroundStyle(theme.onPrimary)
                .disabled(renderedImage == nil)
                .accessibilityIdentifier("encoder.share.export")
            }
            .padding()
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    private func updatePreview() {
        renderedImage = EncoderShareCardRenderer.render(
            analysis: analysis,
            athleteName: athleteName,
            date: date,
            format: format,
            dark: !lightTheme,
            colorblindMode: colorblindMode,
            language: language,
            locale: locale,
            units: units
        )
    }

    private func exportAndSharePNG() {
        guard let renderedImage, let data = renderedImage.pngData() else { return }
        cleanupShareTempFile()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-encoder-share-\(UUID().uuidString).png")
        do {
            try data.write(to: url, options: [.atomic])
            sharedTempURL = url
            sharedFile = ShareCardSheet.SharedPNGFile(url: url)
        } catch {
            // Fail closed.
        }
    }

    private func cleanupShareTempFile() {
        if let sharedTempURL {
            try? FileManager.default.removeItem(at: sharedTempURL)
            self.sharedTempURL = nil
        }
    }
}
#endif
