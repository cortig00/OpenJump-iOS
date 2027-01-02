#if os(iOS)
import SwiftUI
import OpenJumpCore

struct AngleFrameTray: View {
    let draft: AngleAnalysisDraftState
    let images: [AngleFrameId: UIImage]
    var thumbnails: [AngleFrameId: UIImage] = [:]
    let formula: AngleReadingFormula
    let selected: AngleFrameId?
    let language: AppLanguage
    let select: (AngleFrameDraft) -> Void
    let move: (AngleFrameId, Int) -> Void
    let delete: (AngleFrameId) -> Void
    var canDelete: Bool = true
    @Environment(\.locale) private var locale

    var body: some View {
        let deltas = AngleStopwatch.consecutiveDeltasUs(ptsUs: draft.frames.map(\.anchor.sourcePtsUs))
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(draft.frames.enumerated()), id: \.element.id) { index, frame in
                        if index > 0, deltas.indices.contains(index), let delta = deltas[index], delta != 0 {
                            Text(verbatim: AngleStopwatch.formatDelta(
                                fromPtsUs: draft.frames[index - 1].anchor.sourcePtsUs,
                                toPtsUs: frame.anchor.sourcePtsUs,
                                locale: locale
                            ))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.mint)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08), in: Capsule())
                            .accessibilityIdentifier("angles.filmstrip.delta.\(frame.id.value)")
                        }
                        HStack(spacing: 0) {
                            Button { select(frame) } label: {
                                HStack(spacing: 6) {
                                    if let image = thumbnails[frame.id] ?? images[frame.id] {
                                        Image(uiImage: image).resizable().scaledToFill()
                                            .frame(width: 42, height: 46).clipped()
                                    }
                                    VStack(alignment: .leading) {
                                        Text(verbatim: "#\(frame.anchor.frameIndex + 1)").font(.caption2)
                                        if let angle = frame.editor.angles.first,
                                           let reading = AngleClinicalMath.evaluate(angle: angle, formula: formula),
                                           frame.editor.draft.points.isEmpty {
                                            Text(verbatim: reading.displayDegrees.formatted(.number.precision(.fractionLength(1)).locale(locale)) + "°")
                                                .font(.caption.bold().monospacedDigit())
                                        } else {
                                            Image(systemName: "pencil").foregroundStyle(.orange)
                                        }
                                    }
                                }.contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(selected == frame.id ? .isSelected : [])
                            .accessibilityIdentifier("angles.filmstrip.\(frame.id.value)")
                            Menu {
                                Button { move(frame.id, -1) } label: {
                                    Label(AppText.string("angles.cursor.left", language: language), systemImage: "arrow.left")
                                }.disabled(index == 0)
                                Button { move(frame.id, 1) } label: {
                                    Label(AppText.string("angles.cursor.right", language: language), systemImage: "arrow.right")
                                }.disabled(index == draft.frames.count - 1)
                                Button(role: .destructive) { delete(frame.id) } label: {
                                    Label(AppText.string("angles.deleteFrame", language: language), systemImage: "trash")
                                }
                                .disabled(!canDelete)
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                        }
                        .background(Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected == frame.id ? Color.mint : .clear, lineWidth: 2).allowsHitTesting(false))
                        .id(frame.id)
                    }
                }
            }
            .onChange(of: selected) { id in
                if let id { reader.scrollTo(id, anchor: .center) }
            }
        }
        .frame(height: 48)
    }
}
#endif
