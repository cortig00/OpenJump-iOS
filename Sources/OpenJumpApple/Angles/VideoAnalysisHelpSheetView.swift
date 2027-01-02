#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Interactive 3-tab user guide for the Kinovea-style Video Analysis module:
/// Quick Start workflow, Tool Dock legend, and Biomechanics Filming Tips.
struct VideoAnalysisHelpSheetView: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accent
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text(text("videoAnalysis.help.tabWorkflow")).tag(0)
                    Text(text("videoAnalysis.help.tabTools")).tag(1)
                    Text(text("videoAnalysis.help.tabTips")).tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.sm)
                .accessibilityIdentifier("videoAnalysis.help.tabs")

                ScrollView {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        switch tab {
                        case 0:
                            workflowSection
                        case 1:
                            toolsSection
                        default:
                            tipsSection
                        }
                    }
                    .padding(OpenJumpSpacing.lg)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .id(tab)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(text("videoAnalysis.help.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("common.done")) { dismiss() }
                        .accessibilityIdentifier("videoAnalysis.help.done")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("videoAnalysis.helpSheet")
    }

    private var workflowSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            AngleIntroGuide()
                .frame(maxHeight: 165)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))

            stepCard(
                number: "1",
                icon: "slider.horizontal.3",
                titleKey: "videoAnalysis.help.step1.title",
                bodyKey: "videoAnalysis.help.step1.body"
            )
            stepCard(
                number: "2",
                icon: "hand.tap",
                titleKey: "videoAnalysis.help.step2.title",
                bodyKey: "videoAnalysis.help.step2.body"
            )
            stepCard(
                number: "3",
                icon: "stopwatch",
                titleKey: "videoAnalysis.help.step3.title",
                bodyKey: "videoAnalysis.help.step3.body"
            )
            stepCard(
                number: "4",
                icon: "film.stack",
                titleKey: "videoAnalysis.help.step4.title",
                bodyKey: "videoAnalysis.help.step4.body"
            )
        }
    }

    private var toolsSection: some View {
        OpenJumpCard {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                diagramToolRow(diagram: .angle3, titleKey: "angles.tool.angle3Point", bodyKey: "videoAnalysis.help.tool.angle3Body")
                Divider()
                diagramToolRow(diagram: .inclination, titleKey: "videoAnalysis.help.tool.inclinationTitle", bodyKey: "videoAnalysis.help.tool.inclinationBody")
                Divider()
                diagramToolRow(diagram: .track, titleKey: "angles.track.title", bodyKey: "videoAnalysis.help.tool.trackBody")
                Divider()
                diagramToolRow(diagram: .guides, titleKey: "angles.overlay.title", bodyKey: "videoAnalysis.help.tool.guidesBody")
                Divider()
                diagramToolRow(diagram: .dual, titleKey: "angles.dual.title", bodyKey: "videoAnalysis.help.tool.dualBody")
            }
        }
    }

    private enum ToolDiagram {
        case angle3, inclination, track, guides, dual
    }

    private func diagramToolRow(diagram: ToolDiagram, titleKey: String, bodyKey: String) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.md) {
            ToolMiniDiagram(kind: diagram)
                .frame(width: 54, height: 54)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text(titleKey)).font(.headline)
                Text(text(bodyKey))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tipsSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            OpenJumpCard {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    tipRow(icon: "camera.fill", titleKey: "videoAnalysis.help.tip1.title", bodyKey: "videoAnalysis.help.tip1.body")
                    Divider()
                    tipRow(icon: "speedometer", titleKey: "videoAnalysis.help.tip2.title", bodyKey: "videoAnalysis.help.tip2.body")
                    Divider()
                    tipRow(icon: "scope", titleKey: "videoAnalysis.help.tip3.title", bodyKey: "videoAnalysis.help.tip3.body")
                }
            }
            OpenJumpCard(surface: .container) {
                HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text(text("videoAnalysis.help.disclaimer"))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func stepCard(number: String, icon: String, titleKey: String, bodyKey: String) -> some View {
        OpenJumpCard {
            HStack(alignment: .top, spacing: OpenJumpSpacing.md) {
                ZStack {
                    Circle().fill(theme.primaryContainer)
                    Text(verbatim: number)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(theme.primary)
                }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                        Text(text(titleKey)).font(.headline)
                    }
                    Text(text(bodyKey))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tipRow(icon: String, titleKey: String, bodyKey: String) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(theme.primary)
                .frame(width: 28, height: 28)
                .background(theme.primaryContainer, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text(titleKey)).font(.headline)
                Text(text(bodyKey))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private struct ToolMiniDiagram: View {
        let kind: ToolDiagram
        var body: some View {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let mint = Color(red: 0.35, green: 0.90, blue: 0.72)
                let orange = Color.orange
                let cyan = Color.cyan

                switch kind {
                case .angle3:
                    let a = CGPoint(x: w * 0.28, y: h * 0.24)
                    let b = CGPoint(x: w * 0.34, y: h * 0.74)
                    let c = CGPoint(x: w * 0.78, y: h * 0.60)
                    var rays = Path()
                    rays.move(to: a); rays.addLine(to: b); rays.addLine(to: c)
                    context.stroke(rays, with: .color(mint), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    var arc = Path()
                    arc.addArc(center: b, radius: 13, startAngle: .degrees(-18), endAngle: .degrees(-98), clockwise: true)
                    context.stroke(arc, with: .color(mint.opacity(0.85)), lineWidth: 1.8)
                    for pt in [a, b, c] {
                        let r: CGFloat = 3.2
                        context.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)), with: .color(mint))
                    }
                    context.draw(Text(verbatim: "92°").font(.system(size: 8.5, weight: .bold)).foregroundColor(.white), at: CGPoint(x: w * 0.62, y: h * 0.30))

                case .inclination:
                    let a = CGPoint(x: w * 0.72, y: h * 0.24)
                    let b = CGPoint(x: w * 0.26, y: h * 0.74)
                    let c = CGPoint(x: w * 0.80, y: h * 0.74)
                    var ref = Path()
                    ref.move(to: b); ref.addLine(to: c)
                    context.stroke(ref, with: .color(.white.opacity(0.65)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 3]))
                    var seg = Path()
                    seg.move(to: a); seg.addLine(to: b)
                    context.stroke(seg, with: .color(mint), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    var arc = Path()
                    arc.addArc(center: b, radius: 15, startAngle: .degrees(0), endAngle: .degrees(-47), clockwise: true)
                    context.stroke(arc, with: .color(mint), lineWidth: 1.6)
                    for pt in [a, b] {
                        let r: CGFloat = 3.2
                        context.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)), with: .color(mint))
                    }
                    context.draw(Text(verbatim: "47°").font(.system(size: 8.5, weight: .bold)).foregroundColor(.white), at: CGPoint(x: w * 0.74, y: h * 0.56))

                case .track:
                    var trail = Path()
                    trail.move(to: CGPoint(x: w * 0.20, y: h * 0.78))
                    trail.addCurve(
                        to: CGPoint(x: w * 0.72, y: h * 0.28),
                        control1: CGPoint(x: w * 0.30, y: h * 0.40),
                        control2: CGPoint(x: w * 0.55, y: h * 0.62)
                    )
                    context.stroke(trail, with: .color(orange.opacity(0.9)), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                    let tip = CGPoint(x: w * 0.72, y: h * 0.28)
                    let r: CGFloat = 7
                    context.stroke(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)), with: .color(orange), lineWidth: 1.8)
                    context.fill(Path(ellipseIn: CGRect(x: tip.x - 2, y: tip.y - 2, width: 4, height: 4)), with: .color(orange))

                case .guides:
                    var grid = Path()
                    for frac in [0.25, 0.5, 0.75] {
                        grid.move(to: CGPoint(x: w * frac, y: h * 0.14))
                        grid.addLine(to: CGPoint(x: w * frac, y: h * 0.86))
                        grid.move(to: CGPoint(x: w * 0.14, y: h * frac))
                        grid.addLine(to: CGPoint(x: w * 0.86, y: h * frac))
                    }
                    context.stroke(grid, with: .color(.white.opacity(0.28)), lineWidth: 0.9)
                    var plumb = Path()
                    plumb.move(to: CGPoint(x: w * 0.5, y: h * 0.12))
                    plumb.addLine(to: CGPoint(x: w * 0.5, y: h * 0.88))
                    plumb.move(to: CGPoint(x: w * 0.12, y: h * 0.5))
                    plumb.addLine(to: CGPoint(x: w * 0.88, y: h * 0.5))
                    context.stroke(plumb, with: .color(cyan), style: StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                    context.fill(Path(ellipseIn: CGRect(x: w * 0.5 - 3, y: h * 0.5 - 3, width: 6, height: 6)), with: .color(cyan))

                case .dual:
                    let left = CGRect(x: w * 0.12, y: h * 0.20, width: w * 0.35, height: h * 0.60)
                    let right = CGRect(x: w * 0.53, y: h * 0.20, width: w * 0.35, height: h * 0.60)
                    context.fill(Path(roundedRect: left, cornerRadius: 4), with: .color(.white.opacity(0.14)))
                    context.fill(Path(roundedRect: right, cornerRadius: 4), with: .color(.white.opacity(0.14)))
                    context.stroke(Path(roundedRect: left, cornerRadius: 4), with: .color(mint.opacity(0.8)), lineWidth: 1.2)
                    context.stroke(Path(roundedRect: right, cornerRadius: 4), with: .color(mint.opacity(0.8)), lineWidth: 1.2)
                    context.fill(Path(ellipseIn: CGRect(x: w * 0.5 - 5, y: h * 0.5 - 5, width: 10, height: 10)), with: .color(mint))
                }
            }
            .background(Color(red: 0.08, green: 0.11, blue: 0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        }
    }
}
#endif
