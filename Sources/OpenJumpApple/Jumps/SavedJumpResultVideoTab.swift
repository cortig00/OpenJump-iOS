#if os(iOS)
import SwiftUI
import OpenJumpCore

struct SavedJumpResultVideoTab: View {
    let videoURL: URL?
    let videoLoading: Bool
    let inspection: EncoderVideoTracker.VideoInspection?
    let events: [JumpEventMark]
    let analysisLoading: Bool
    let analysisError: String?
    let language: AppLanguage
    let locale: Locale
    var initialSeekPtsUs: Int64? = nil
    @Environment(\.openJumpTheme) private var theme
    var body: some View {
        Group {
            if videoLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.background)
                    .accessibilityIdentifier("measurement.video.loading")
            } else if let videoURL {
                JumpReviewPlayer(
                    url: videoURL, inspection: inspection,
                    events: events, language: language, locale: locale,
                    initialSeekPtsUs: initialSeekPtsUs
                ) {
                    if let analysisError {
                        Text(verbatim: analysisError)
                            .font(.footnote)
                            .foregroundStyle(Color(red: 1.0, green: 0.54, blue: 0.50))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("measurement.video.analysisError")
                    }
                    if events.isEmpty {
                        if analysisLoading {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity, minHeight: 28)
                        } else if analysisError == nil {
                            // Legacy temporal rows (or rows without stored marks)
                            // may still have an archived video; show it without
                            // inventing milestone positions.
                            Text(AppText.string("history.legacyNotice", language: language))
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.72))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("measurement.video.noMarks")
                        }
                    }
                }
                .id(videoURL)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OpenJumpEmptyState(
                    title: AppText.string("encoder.video.unavailable", language: language),
                    systemImage: "film.slash"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.background)
                .accessibilityIdentifier("measurement.video.unavailable")
            }
        }
    }
}
#endif
