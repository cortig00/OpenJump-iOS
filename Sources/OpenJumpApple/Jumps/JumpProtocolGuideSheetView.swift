#if os(iOS)
import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OpenJumpCore

/// Full jump-protocol reference adapted from Android 1.6
/// `JumpsGuideScreen` + `JumpProtocolGuideContent`: browsable across all
/// protocols via chips, animated athlete guide with synced marking-event
/// callouts, then marking/execution/camera/limits cards.
@MainActor
struct JumpAllProtocolsGuideSheetView: View {
    @State private var side: String
    let markMovementStart: Bool
    let language: AppLanguage

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var activeProtocol: SavedProtocol

    private static let orderedProtocols: [SavedProtocol] = [
        .cmj, .sj, .abalakov, .unilateral, .asymmetry, .dropJump,
    ]

    init(initialProtocol: SavedProtocol, selectedSide: String?, markMovementStart: Bool, language: AppLanguage) {
        _side = State(initialValue: selectedSide == "RIGHT" ? "RIGHT" : "LEFT")
        self.markMovementStart = markMovementStart
        self.language = language
        _activeProtocol = State(initialValue: initialProtocol)
    }

    private var dark: Bool { colorScheme == .dark }

    private var guidance: ProtocolGuidance? {
        ProtocolGuidanceCatalog.guidance(for: activeProtocol, markMovementStart: markMovementStart)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("protocol.guide.title", language: language))
                    .font(.title2.bold())
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.bold())
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(theme.onSurface)
                .accessibilityLabel(AppText.string("common.close", language: language))
                .accessibilityIdentifier("jumps.guide.close")
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.lg)
            .padding(.bottom, OpenJumpSpacing.sm)

            chipsRow

            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    if let guidance {
                        heroHeader
                        JumpAnimationGuideView(
                            protocolKey: activeProtocol,
                            side: $side,
                            markMovementStart: markMovementStart,
                            language: language,
                            description: AppText.string(guidance.illustrationDescriptionKey, language: language))
                        markingCard(guidance: guidance)
                        executionCard(guidance: guidance)
                        cameraCard(guidance: guidance)
                        limitsCard(guidance: guidance)
                    }
                }
                .padding(OpenJumpSpacing.lg)
            }
        }
        .background(theme.background.ignoresSafeArea())
        .foregroundStyle(theme.onSurface)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("jumps.protocolGuide")
    }

    // MARK: Chips

    @ViewBuilder
    private var chipsRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(Self.orderedProtocols, id: \.rawValue) { protocolKey in
                        let isSelected = protocolKey == activeProtocol
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { activeProtocol = protocolKey }
                        } label: {
                            Text(chipLabel(for: protocolKey))
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .padding(.horizontal, OpenJumpSpacing.md)
                                .frame(minHeight: 40)
                                .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                                .background(
                                    isSelected ? theme.primary : theme.surfaceContainerHigh,
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
                        .accessibilityIdentifier("jumps.guide.chip." + protocolKey.rawValue)
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
            }
            .onAppear {
                proxy.scrollTo(activeProtocol.rawValue, anchor: .center)
            }
            .onChange(of: activeProtocol) { protocolKey in
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(protocolKey.rawValue, anchor: .center)
                }
            }
        }
        .padding(.bottom, OpenJumpSpacing.sm)
        Divider().overlay(theme.outlineVariant.opacity(0.5))
    }

    private func chipLabel(for protocolKey: SavedProtocol) -> String {
        switch protocolKey {
        case .cmj: return "CMJ"
        case .sj: return "Squat Jump"
        case .abalakov: return "Abalakov"
        case .unilateral: return AppText.string("protocol.UNILATERAL", language: language)
        case .dropJump: return "Drop Jump"
        default: return AppText.string(protocolKey.titleKey, language: language)
        }
    }

    // MARK: Hero header

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string(activeProtocol.titleKey, language: language))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.onPrimaryContainer)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(theme.primaryContainer, in: Capsule())
            Text(AppText.string(jumpProtocolCatalogDescriptionKey(for: activeProtocol), language: language))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }


    // MARK: Cards

    private func guideCard(
        titleKey: String,
        systemImage: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            HStack(spacing: OpenJumpSpacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.primary.opacity(0.12))
                        .frame(width: 30, height: 30)
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.primary)
                }
                Text(AppText.string(titleKey, language: language))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            content()
        }
        .padding(OpenJumpSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(theme.outlineVariant.opacity(0.55), lineWidth: 1))
    }

    private func timelineRow(
        number: Int,
        badgeColor: Color,
        badgeContentColor: Color,
        showConnector: Bool,
        @ViewBuilder content: () -> some View
    ) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.md) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(badgeColor).frame(width: 24, height: 24)
                    Text(verbatim: "\(number)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(badgeContentColor)
                }
                if showConnector {
                    Rectangle()
                        .fill(badgeColor.opacity(0.28))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            VStack(alignment: .leading, spacing: 2) {
                content()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.bottom, showConnector ? OpenJumpSpacing.sm : 0)
        }
    }

    private struct MarkingStep {
        let titleKey: String
        let hintKey: String
        let accent: Color
    }

    private func markingSteps(for protocolKey: SavedProtocol) -> [MarkingStep] {
        let start = JumpGuidePalette.startColor(dark: dark)
        let takeoff = JumpGuidePalette.takeoffColor(dark: dark)
        let landing = JumpGuidePalette.landingColor(dark: dark)
        switch protocolKey {
        case .cmj, .abalakov, .unilateral, .asymmetry:
            var steps: [MarkingStep] = []
            if markMovementStart {
                steps.append(MarkingStep(
                    titleKey: "jumps.event.movementStart",
                    hintKey: "guidance.instruction.movementStart", accent: start))
            }
            steps.append(MarkingStep(
                titleKey: "jumps.event.takeoff",
                hintKey: "guidance.instruction.takeoff", accent: takeoff))
            steps.append(MarkingStep(
                titleKey: "jumps.event.landing",
                hintKey: "guidance.instruction.landing", accent: landing))
            return steps
        case .sj:
            return [
                MarkingStep(titleKey: "jumps.event.takeoff", hintKey: "guidance.instruction.takeoff", accent: takeoff),
                MarkingStep(titleKey: "jumps.event.landing", hintKey: "guidance.instruction.landing", accent: landing),
            ]
        case .dropJump:
            return [
                MarkingStep(titleKey: "jumps.event.initialContact", hintKey: "guidance.instruction.initialContact", accent: start),
                MarkingStep(titleKey: "jumps.event.takeoff", hintKey: "guidance.instruction.takeoff", accent: takeoff),
                MarkingStep(titleKey: "jumps.event.landing", hintKey: "guidance.instruction.landing", accent: landing),
            ]
        case .horizontal:
            return [
                MarkingStep(titleKey: "guidance.horizontal.reference", hintKey: "guidance.instruction.horizontalCalibrate", accent: start),
                MarkingStep(titleKey: "jumps.event.takeoff", hintKey: "guidance.instruction.horizontalStart", accent: takeoff),
                MarkingStep(titleKey: "jumps.event.landing", hintKey: "guidance.instruction.horizontalHeel", accent: landing),
            ]
        }
    }

    private func markingCard(guidance: ProtocolGuidance) -> some View {
        let steps = markingSteps(for: activeProtocol)
        return guideCard(titleKey: "protocol.guide.marking", systemImage: "list.clipboard") {
            if steps.isEmpty {
                Text(AppText.string(guidance.markingSummaryKey, language: language))
            } else {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    timelineRow(
                        number: index + 1,
                        badgeColor: step.accent,
                        badgeContentColor: dark ? Color(red: 14 / 255.0, green: 29 / 255.0, blue: 27 / 255.0) : .white,
                        showConnector: index < steps.count - 1) {
                        Text(AppText.string(step.titleKey, language: language))
                            .font(.subheadline.weight(.semibold))
                        Text(AppText.string(step.hintKey, language: language))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if activeProtocol == .asymmetry {
                    Divider().overlay(theme.outlineVariant.opacity(0.45))
                    Text(AppText.string(guidance.markingSummaryKey, language: language))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func executionCard(guidance: ProtocolGuidance) -> some View {
        guideCard(titleKey: "protocol.guide.execution", systemImage: "figure.run") {
            if activeProtocol == .asymmetry {
                ForEach(["LEFT", "RIGHT"], id: \.self) { leg in
                    Text(AppText.string(leg == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language))
                        .font(.subheadline.bold())
                    JumpSequenceArtwork(protocolKey: activeProtocol, sideIsLeft: leg == "LEFT")
                }
            } else {
                JumpSequenceArtwork(protocolKey: activeProtocol, sideIsLeft: side == "LEFT")
            }
            ForEach(Array(guidance.executionCueKeys.enumerated()), id: \.offset) { index, key in
                timelineRow(
                    number: index + 1,
                    badgeColor: theme.primaryContainer,
                    badgeContentColor: theme.onPrimaryContainer,
                    showConnector: index < guidance.executionCueKeys.count - 1) {
                    Text(AppText.string(key, language: language))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func cameraCard(guidance: ProtocolGuidance) -> some View {
        guideCard(titleKey: "protocol.guide.camera", systemImage: "video.fill") {
            Text(AppText.string(guidance.cameraCueKey, language: language))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metricChipKeys(for protocolKey: SavedProtocol) -> [String] {
        switch protocolKey {
        case .cmj, .abalakov, .unilateral:
            var keys = ["guidance.metric.height", "guidance.metric.flightTime", "guidance.metric.takeoffVelocity"]
            if markMovementStart {
                keys.append(contentsOf: ["guidance.metric.timeToTakeoff", "guidance.metric.rsiMod"])
            }
            return keys
        case .sj:
            return ["guidance.metric.height", "guidance.metric.flightTime", "guidance.metric.takeoffVelocity"]
        case .asymmetry:
            var keys = ["guidance.metric.asymmetry", "guidance.metric.height", "guidance.metric.flightTime"]
            if markMovementStart { keys.append("guidance.metric.rsiMod") }
            return keys
        case .dropJump:
            return ["guidance.metric.rsi", "guidance.metric.height", "guidance.metric.contactTime", "guidance.metric.flightTime"]
        case .horizontal:
            return ["guidance.metric.horizontalDistance", "guidance.metric.relativeHorizontalDistance"]
        }
    }

    private func limitsCard(guidance: ProtocolGuidance) -> some View {
        guideCard(titleKey: "protocol.guide.limits", systemImage: "chart.bar") {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(metricChipKeys(for: activeProtocol), id: \.self) { key in
                    Text(AppText.string(key, language: language))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.onSurface)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                }
            }
            Divider().overlay(theme.outlineVariant.opacity(0.45))
            HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .padding(.top, 2)
                Text(AppText.string(guidance.limitsKey, language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Minimal wrapping row layout for metric chips (Android FlowRow).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    // Explicit makeCache avoids referencing SwiftUI's default Void-cache witness,
    // which newer iOS SDKs emit as a non-weak SwiftUICore symbol and crash dyld on iOS 16.
    func makeCache(subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rows: [[LayoutSubviews.Element]] = [[]]
        var rowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0, rowWidth + spacing + size.width > maxWidth {
                rows.append([])
                rowWidth = 0
            }
            if rowWidth > 0 { rowWidth += spacing }
            rowWidth += size.width
            rows[rows.count - 1].append(subview)
        }
        var height: CGFloat = 0
        for (index, row) in rows.enumerated() {
            let rowHeight = row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            height += rowHeight
            if index < rows.count - 1 { height += lineSpacing }
        }
        return CGSize(width: maxWidth == .infinity ? rowWidth : maxWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + spacing + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
#endif
