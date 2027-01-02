#if os(iOS)
import SwiftUI
import Photos
import PhotosUI
import OpenJumpCore

extension AnglePlacementTemplate {
    var artwork: String? {
        switch self {
        case .free, .cervicalExtension, .cervicalFlexion: return nil
        case .ankleDorsiflexion: return "ANKLE_LUNGE"
        default: return rawValue.uppercased()
        }
    }
}

/// Offline render of Android AngleGuideIllustration.draw (06215b921d63).
struct AngleIntroGuide: View {
    var body: some View {
        GuideVideoLoopView(scene: "angle-squat")
    }
}

struct AngleSetupView: View {
    @ObservedObject var state: AppState
    let template: AnglePlacementTemplate
    let title: String
    let setup: String?
    @Binding var side: AngleBodySide?
    @Binding var selection: PhotosPickerItem?
    @Binding var still: PhotosPickerItem?
    @Binding var files: Bool
    let busy: Bool
    var importProgress: Double? = nil
    let choose: () -> Void
    let record: () -> Void
    let demo: () -> Void
    @Environment(\.openJumpAccent) private var accent
    private var language: AppLanguage { state.preferences.language }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if let scene = template.artwork {
                    GuideArtwork(scene: scene)
                } else if template == .free {
                    AngleIntroGuide()
                }
            }
            .frame(maxHeight: 192)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            OpenJumpCard {
                VStack(alignment: .leading, spacing: 12) {
                    Button(action: choose) {
                        HStack {
                            Image(systemName: "figure.flexibility").foregroundStyle(accent)
                            Text(verbatim: title).font(.headline)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").foregroundStyle(accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("angles.template")
                    Text(setup ?? text("angles.intro.mark")).font(.subheadline)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Picker(text("angles.side"), selection: $side) {
                        Text(text("angles.side.unspecified")).tag(AngleBodySide?.none)
                        ForEach(AngleBodySide.allCases, id: \.self) { value in
                            Text(text(value.titleKey)).tag(Optional(value))
                        }
                    }.pickerStyle(.segmented)
                }
            }
            Button(action: demo) {
                Label(text("angles.demo"), systemImage: "play.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityIdentifier("angles.demo")
        }
        .disabled(busy)
    }
}

extension SavedAngleAnalysis {
    func angleValue(locale: Locale) -> String {
        guard let reading = frames.first?.marks.first?.reading(formula: effectiveFormula) else { return "—" }
        return reading.displayDegrees.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "°"
    }
}

struct AngleThumbnail: View {
    let frame: SavedAngleFrame?
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Color.secondary.opacity(0.1)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "angle") }
        }
        .frame(width: 56, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: frame?.imageKey) {
            image = nil
            guard let frame else { return }
            let data = await Task.detached(priority: .utility) {
                try? PrivateAngleImageStore.defaultStore().readVerified(key: frame.imageKey,
                    expectedSha256: frame.imageSha256, expectedByteCount: frame.imageByteCount)
            }.value
            guard let data, !Task.isCancelled else { return }
            image = await ImageDownsampleCache.shared.image(for: data, key: frame.imageKey, maxPixel: 160)
        }
    }
}
#endif
