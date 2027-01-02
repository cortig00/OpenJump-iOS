#if os(iOS)
import SwiftUI
import OpenJumpCore

struct MetricGlossary: View {
    enum Topic { case jumps, encoder, all }
    let language: AppLanguage
    var topic: Topic = .all

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                if topic != .encoder {
                    entry("TTO · " + text("metric.TIME_TO_TAKEOFF_MS"), "glossary.tto")
                    entry("RSI-mod", "glossary.rsi")
                }
                if topic == .all {
                    entry("hₚₒ · " + text("fvp.pushOffMode"), "fvp.pushOffHint")
                }
                if topic != .jumps {
                    entry(text("encoder.bestMcv").contains("VCM") ? "VCM" : "MCV", "encoder.help.mcvBody")
                    entry(text("encoder.mpvShort"), "encoder.help.mpvBody")
                    entry("VL · " + text("encoder.velocityLoss"), "encoder.help.vlBody")
                    entry("RIR", "encoder.help.rirBody")
                    entry("ROM", "encoder.help.romBody")
                }
            }
            .padding(.vertical, OpenJumpSpacing.sm)
        } label: {
            Label(text("glossary.title"), systemImage: "info.circle")
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("metrics.glossary")
    }

    private func entry(_ title: String, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.subheadline.bold())
            Text(text(key)).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
#endif
