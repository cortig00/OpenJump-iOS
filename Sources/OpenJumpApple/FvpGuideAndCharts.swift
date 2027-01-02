#if os(iOS)
import SwiftUI
import OpenJumpCore

// MARK: - Plain-Language Interpretation

enum FvpImbalanceZone: String, Equatable {
    case highForceDeficit
    case moderateForceDeficit
    case balanced
    case moderateVelocityDeficit
    case highVelocityDeficit
    case unavailable
}

struct FvpInterpretation: Equatable {
    let zone: FvpImbalanceZone
    let imbalancePercent: Double?
    let titleKey: String
    let summaryKey: String
    let prescriptionKey: String

    static func evaluate(profile: FvpProfileResult) -> FvpInterpretation {
        guard let imb = profile.fvImbalancePercent, imb.isFinite else {
            return FvpInterpretation(
                zone: .unavailable,
                imbalancePercent: nil,
                titleKey: "fvp.interp.unavailable.title",
                summaryKey: "fvp.interp.unavailable.summary",
                prescriptionKey: "fvp.interp.unavailable.prescription"
            )
        }
        // Samozino et al. (2012, 2014): imbalance = (Sfv - Sfv_opt) / Sfv_opt * 100.
        // Negative Sfv imbalance means flatter slope than optimal -> force deficit.
        // Positive Sfv imbalance means steeper slope than optimal -> velocity deficit.
        if imb < -40 {
            return FvpInterpretation(
                zone: .highForceDeficit,
                imbalancePercent: imb,
                titleKey: "fvp.interp.highForce.title",
                summaryKey: "fvp.interp.highForce.summary",
                prescriptionKey: "fvp.interp.highForce.prescription"
            )
        } else if imb < -10 {
            return FvpInterpretation(
                zone: .moderateForceDeficit,
                imbalancePercent: imb,
                titleKey: "fvp.interp.modForce.title",
                summaryKey: "fvp.interp.modForce.summary",
                prescriptionKey: "fvp.interp.modForce.prescription"
            )
        } else if imb <= 10 {
            return FvpInterpretation(
                zone: .balanced,
                imbalancePercent: imb,
                titleKey: "fvp.interp.balanced.title",
                summaryKey: "fvp.interp.balanced.summary",
                prescriptionKey: "fvp.interp.balanced.prescription"
            )
        } else if imb <= 40 {
            return FvpInterpretation(
                zone: .moderateVelocityDeficit,
                imbalancePercent: imb,
                titleKey: "fvp.interp.modVelocity.title",
                summaryKey: "fvp.interp.modVelocity.summary",
                prescriptionKey: "fvp.interp.modVelocity.prescription"
            )
        } else {
            return FvpInterpretation(
                zone: .highVelocityDeficit,
                imbalancePercent: imb,
                titleKey: "fvp.interp.highVelocity.title",
                summaryKey: "fvp.interp.highVelocity.summary",
                prescriptionKey: "fvp.interp.highVelocity.prescription"
            )
        }
    }

    func tint(in theme: OpenJumpThemeColors) -> Color {
        switch zone {
        case .balanced: return theme.positive
        case .moderateForceDeficit, .moderateVelocityDeficit: return theme.warning
        case .highForceDeficit, .highVelocityDeficit: return theme.error
        case .unavailable: return theme.onSurfaceVariant
        }
    }
}

func fvpEligibilityProblemKey(_ problem: FvpEligibilityProblem) -> String {
    switch problem {
    case .invalidBodyMass: return "fvp.elig.invalidBodyMass"
    case .tooFewConditions: return "fvp.elig.tooFewConditions"
    case .invalidConditionKey: return "fvp.elig.invalidConditionKey"
    case .duplicateConditionKey: return "fvp.elig.duplicateConditionKey"
    case .duplicateLoad: return "fvp.elig.duplicateLoad"
    case .invalidAddedLoad: return "fvp.elig.invalidAddedLoad"
    case .missingPushOff: return "fvp.elig.missingPushOff"
    case .invalidPushOff: return "fvp.elig.invalidPushOff"
    case .conditionWithoutValidAttempt: return "fvp.elig.conditionWithoutValidAttempt"
    case .invalidHeight: return "fvp.elig.invalidHeight"
    case .identicalSelectedHeights: return "fvp.elig.identicalSelectedHeights"
    case .exclusionReasonMissing: return "fvp.elig.exclusionReasonMissing"
    }
}

func fvpEligibilityFlagKey(_ flag: FvpEligibilityFlag) -> String {
    switch flag {
    case .diagnosticOnlyTwoConditions: return "fvp.flag.diagnosticOnly"
    case .fewConditions: return "fvp.flag.fewConditions"
    case .pushOffOutsideRecommendedRange: return "fvp.flag.pushOffRange"
    case .timingConditional: return "fvp.flag.timingConditional"
    case .timingBlocked: return "fvp.flag.timingBlocked"
    case .timingUnknownNotEligible: return "fvp.flag.timingUnknown"
    case .mixedSelectedMethods: return "fvp.flag.mixedMethods"
    }
}

func fvpWarningActionKey(_ warning: FvpWarning) -> String {
    switch warning {
    case .fewPoints: return "fvp.warningAction.fewPoints"
    case .narrowVelocityRange: return "fvp.warningAction.narrowVelocityRange"
    case .lowR2: return "fvp.warningAction.lowR2"
    case .nonPhysical: return "fvp.warningAction.nonPhysical"
    case .highExtrapolation: return "fvp.warningAction.highExtrapolation"
    case .fps30Blocked: return "fvp.warningAction.fps30Blocked"
    }
}

// MARK: - Biomechanical h_po Illustration

struct FvpPushOffDiagram: View {
    @Environment(\.openJumpTheme) private var theme
    let language: AppLanguage

    var body: some View {
        VStack(spacing: OpenJumpSpacing.xs) {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let floorY = h - 22
                let ink = theme.onSurface
                let muted = theme.onSurfaceVariant
                let accent = theme.primary

                let leftMargin: CGFloat = 54
                let rightMargin: CGFloat = 56
                let innerW = max(120, w - leftMargin - rightMargin)

                // Ground baseline.
                var ground = Path()
                ground.move(to: CGPoint(x: 16, y: floorY))
                ground.addLine(to: CGPoint(x: w - 16, y: floorY))
                context.stroke(ground, with: .color(muted.opacity(0.6)), lineWidth: 1.5)

                // Left figure: Standing extended (L_leg = hip to toes).
                let leftX = leftMargin + innerW * 0.22
                let leftHipY = floorY - h * 0.56
                let leftShoulderY = leftHipY - h * 0.22
                let leftHeadCenter = CGPoint(x: leftX, y: leftShoulderY - 12)
                drawStickFigure(
                    in: &context,
                    head: leftHeadCenter,
                    shoulder: CGPoint(x: leftX, y: leftShoulderY),
                    hip: CGPoint(x: leftX, y: leftHipY),
                    knee: CGPoint(x: leftX + 2, y: floorY - h * 0.29),
                    foot: CGPoint(x: leftX, y: floorY),
                    ink: ink
                )

                // L_leg vertical measure bracket.
                let legBracketX = leftX - 18
                drawBracket(
                    in: &context,
                    x: legBracketX,
                    topY: leftHipY,
                    bottomY: floorY,
                    color: theme.dataBlue,
                    tickDir: 1
                )
                context.draw(
                    Text(verbatim: "L_leg").font(.caption2.weight(.bold)).foregroundColor(theme.dataBlue),
                    at: CGPoint(x: legBracketX - 4, y: (leftHipY + floorY) / 2),
                    anchor: .trailing
                )

                // Right figure: Squat start position (h_start = hip to ground).
                let rightX = leftMargin + innerW * 0.70
                let crouchHipY = floorY - h * 0.30
                let crouchHip = CGPoint(x: rightX - 6, y: crouchHipY)
                let crouchShoulderY = crouchHipY - h * 0.20
                let crouchHeadCenter = CGPoint(x: rightX + 12, y: crouchShoulderY - 10)
                drawStickFigure(
                    in: &context,
                    head: crouchHeadCenter,
                    shoulder: CGPoint(x: rightX + 10, y: crouchShoulderY),
                    hip: crouchHip,
                    knee: CGPoint(x: rightX + 18, y: floorY - h * 0.19),
                    foot: CGPoint(x: rightX + 4, y: floorY),
                    ink: ink
                )

                // Dashed horizontal guides from both hips to the h_po strip.
                let bandX = w - rightMargin - 12
                let bracketX = bandX + 14

                var topGuide = Path()
                topGuide.move(to: CGPoint(x: leftX + 5, y: leftHipY))
                topGuide.addLine(to: CGPoint(x: bracketX, y: leftHipY))
                context.stroke(topGuide, with: .color(accent.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                var bottomGuide = Path()
                bottomGuide.move(to: CGPoint(x: crouchHip.x + 5, y: crouchHipY))
                bottomGuide.addLine(to: CGPoint(x: bracketX, y: crouchHipY))
                context.stroke(bottomGuide, with: .color(muted.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                // Highlighted h_po region between extended hip and crouched hip.
                let hpoRect = CGRect(x: bandX, y: leftHipY, width: 12, height: crouchHipY - leftHipY)
                context.fill(Path(roundedRect: hpoRect, cornerRadius: 3), with: .color(accent.opacity(0.18)))
                drawBracket(
                    in: &context,
                    x: bracketX,
                    topY: leftHipY,
                    bottomY: crouchHipY,
                    color: accent,
                    tickDir: -1
                )
                context.draw(
                    Text(verbatim: "h_po").font(.caption2.weight(.bold)).foregroundColor(accent),
                    at: CGPoint(x: bracketX + 4, y: (leftHipY + crouchHipY) / 2),
                    anchor: .leading
                )

                // h_start bracket below crouch hip.
                let h0BracketX = crouchHip.x - 16
                drawBracket(
                    in: &context,
                    x: h0BracketX,
                    topY: crouchHipY,
                    bottomY: floorY,
                    color: muted,
                    tickDir: 1
                )
                context.draw(
                    Text(verbatim: "h₀").font(.caption2.weight(.semibold)).foregroundColor(muted),
                    at: CGPoint(x: h0BracketX - 4, y: (crouchHipY + floorY) / 2),
                    anchor: .trailing
                )

                // Hip dots.
                let leftDot = Path(ellipseIn: CGRect(x: leftX - 4, y: leftHipY - 4, width: 8, height: 8))
                context.fill(leftDot, with: .color(accent))
                let rightDot = Path(ellipseIn: CGRect(x: crouchHip.x - 4, y: crouchHip.y - 4, width: 8, height: 8))
                context.fill(rightDot, with: .color(accent))

                // Captions on ground line.
                context.draw(
                    Text(AppText.string("fvp.diagram.extended", language: language)).font(.caption2.weight(.semibold)).foregroundColor(muted),
                    at: CGPoint(x: leftX, y: floorY + 12),
                    anchor: .center
                )
                context.draw(
                    Text(AppText.string("fvp.diagram.crouch", language: language)).font(.caption2.weight(.semibold)).foregroundColor(muted),
                    at: CGPoint(x: rightX, y: floorY + 12),
                    anchor: .center
                )
            }
            .frame(height: 185)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppText.string("fvp.diagram.a11y", language: language))

            Text(AppText.string("fvp.diagram.formula", language: language))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(theme.primary)
                .multilineTextAlignment(.center)
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
    }

    private func drawStickFigure(
        in context: inout GraphicsContext,
        head: CGPoint,
        shoulder: CGPoint,
        hip: CGPoint,
        knee: CGPoint,
        foot: CGPoint,
        ink: Color
    ) {
        let headPath = Path(ellipseIn: CGRect(x: head.x - 7, y: head.y - 7, width: 14, height: 14))
        context.stroke(headPath, with: .color(ink), lineWidth: 2.2)

        var body = Path()
        body.move(to: CGPoint(x: head.x, y: head.y + 7))
        body.addLine(to: shoulder)
        body.addLine(to: hip)
        body.addLine(to: knee)
        body.addLine(to: foot)
        body.addLine(to: CGPoint(x: foot.x + 12, y: foot.y))
        context.stroke(body, with: .color(ink), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
    }

    private func drawBracket(
        in context: inout GraphicsContext,
        x: CGFloat,
        topY: CGFloat,
        bottomY: CGFloat,
        color: Color,
        tickDir: CGFloat
    ) {
        var p = Path()
        p.move(to: CGPoint(x: x + tickDir * 5, y: topY))
        p.addLine(to: CGPoint(x: x, y: topY))
        p.addLine(to: CGPoint(x: x, y: bottomY))
        p.addLine(to: CGPoint(x: x + tickDir * 5, y: bottomY))
        context.stroke(p, with: .color(color), lineWidth: 1.8)
    }
}

// MARK: - Imbalance Gauge (-60% to +60%)

struct FvpImbalanceGauge: View {
    let imbalancePercent: Double
    let language: AppLanguage
    let locale: Locale
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        let clamped = max(-60, min(60, imbalancePercent))
        let fraction = (clamped + 60) / 120.0
        let zoneTint = imbalancePercent.magnitude <= 10
            ? theme.positive
            : (imbalancePercent.magnitude <= 40 ? theme.warning : theme.error)

        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let trackY: CGFloat = 14
                let optimalStart = width * (50.0 / 120.0)
                let optimalWidth = width * (20.0 / 120.0)
                let markerX = width * fraction

                ZStack(alignment: .topLeading) {
                    // Full track.
                    Capsule()
                        .fill(theme.surfaceContainerHigh)
                        .frame(height: 10)
                        .offset(y: trackY - 5)

                    // Moderate warning zones.
                    Capsule()
                        .fill(theme.warning.opacity(0.24))
                        .frame(width: width * (80.0 / 120.0), height: 10)
                        .offset(x: width * (20.0 / 120.0), y: trackY - 5)

                    // Optimal band (-10% to +10%).
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(theme.positive.opacity(0.38))
                        .frame(width: optimalWidth, height: 10)
                        .offset(x: optimalStart, y: trackY - 5)

                    // Center 0% tick.
                    Rectangle()
                        .fill(theme.positive)
                        .frame(width: 1.5, height: 16)
                        .offset(x: width / 2 - 0.75, y: trackY - 8)

                    // Athlete marker.
                    Circle()
                        .fill(zoneTint)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(theme.surface, lineWidth: 2.5))
                        .offset(x: markerX - 9, y: trackY - 9)
                }
            }
            .frame(height: 28)

            HStack {
                Text(AppText.string("fvp.gauge.force", language: language))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                Spacer()
                Text(verbatim: "\(imbalancePercent >= 0 ? "+" : "")\(imbalancePercent.formatted(.number.precision(.fractionLength(0)).locale(locale)))%")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(zoneTint)
                Spacer()
                Text(AppText.string("fvp.gauge.velocity", language: language))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(AppText.string("fvp.imbalance", language: language)): \(imbalancePercent.formatted(.number.precision(.fractionLength(1)).locale(locale)))%")
    }
}

// MARK: - Exhaustive Interactive Guide Sheet

struct FvpGuideSheet: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    // 1. What is FVP
                    guideCard(
                        icon: "sparkles",
                        title: text("fvp.guide.what.title")
                    ) {
                        Text(text("fvp.guide.what.body"))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurface)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                            Text(text("fvp.guide.example.title"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(theme.primary)
                            Text(text("fvp.guide.example.body"))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(OpenJumpSpacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                    }

                    // 2. How to measure h_po
                    guideCard(
                        icon: "ruler",
                        title: text("fvp.guide.hpo.title")
                    ) {
                        FvpPushOffDiagram(language: language)
                        Text(text("fvp.guide.hpo.steps"))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurface)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(text("fvp.guide.hpo.tips"))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // 3. Step-by-step protocol
                    guideCard(
                        icon: "checklist",
                        title: text("fvp.guide.protocol.title")
                    ) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            protocolStep(number: "1", text: text("fvp.guide.protocol.step1"))
                            protocolStep(number: "2", text: text("fvp.guide.protocol.step2"))
                            protocolStep(number: "3", text: text("fvp.guide.protocol.step3"))
                            protocolStep(number: "4", text: text("fvp.guide.protocol.step4"))
                            protocolStep(number: "5", text: text("fvp.guide.protocol.step5"))
                        }
                    }

                    // 4. Glossary & Formulas
                    guideCard(
                        icon: "function",
                        title: text("fvp.guide.glossary.title")
                    ) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                            glossaryItem(symbol: "F, V", formula: "F = m·g·(h/h_po + 1)  ·  V = √(g·h/2)", body: text("fvp.guide.glossary.fv"))
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                            glossaryItem(symbol: "F₀", formula: "F(V = 0)", body: text("fvp.guide.glossary.f0"))
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                            glossaryItem(symbol: "V₀", formula: "V(F = 0) = F₀ / Sfv", body: text("fvp.guide.glossary.v0"))
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                            glossaryItem(symbol: "Pmax", formula: "Pmax = (F₀ · V₀) / 4", body: text("fvp.guide.glossary.pmax"))
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                            glossaryItem(symbol: "Sfv / Sfv_opt", formula: "(Sfv − Sfv_opt) / Sfv_opt × 100", body: text("fvp.guide.glossary.sfv"))
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                            glossaryItem(symbol: "R²", formula: "0.00 – 1.00", body: text("fvp.guide.glossary.r2"))
                        }
                    }

                    // 5. Interpretation bands
                    guideCard(
                        icon: "target",
                        title: text("fvp.guide.bands.title")
                    ) {
                        VStack(spacing: OpenJumpSpacing.sm) {
                            bandRow(range: "< −40%", label: text("fvp.interp.highForce.title"), detail: text("fvp.interp.highForce.prescription"), color: theme.error)
                            bandRow(range: "−40% … −10%", label: text("fvp.interp.modForce.title"), detail: text("fvp.interp.modForce.prescription"), color: theme.warning)
                            bandRow(range: "−10% … +10%", label: text("fvp.interp.balanced.title"), detail: text("fvp.interp.balanced.prescription"), color: theme.positive)
                            bandRow(range: "+10% … +40%", label: text("fvp.interp.modVelocity.title"), detail: text("fvp.interp.modVelocity.prescription"), color: theme.warning)
                            bandRow(range: "> +40%", label: text("fvp.interp.highVelocity.title"), detail: text("fvp.interp.highVelocity.prescription"), color: theme.error)
                        }
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: text("fvp.guide.title"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("common.done")) { dismiss() }
                        .accessibilityIdentifier("fvp.guide.close")
                }
            }
        }
    }

    private func guideCard<Content: View>(icon: String, title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.primary)
                        .frame(width: 28, height: 28)
                        .background(theme.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                        .accessibilityAddTraits(.isHeader)
                }
                content()
            }
        }
    }

    private func protocolStep(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            Text(verbatim: number)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(theme.onPrimary)
                .frame(width: 22, height: 22)
                .background(theme.primary, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(theme.onSurface)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func glossaryItem(symbol: String, formula: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: symbol)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.onSurface)
                Spacer()
                Text(verbatim: formula)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(theme.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.primary.opacity(0.1), in: Capsule())
            }
            Text(body)
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bandRow(range: String, label: String, detail: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                    Text(verbatim: range)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(color)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(OpenJumpSpacing.sm)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
    }
}

// MARK: - Upgraded F-V and P-V Charts

struct FvpChartFV: View {
    let points: [FvpConditionPoint]
    let profile: FvpProfileResult
    let bodyMassKg: Double
    let accent: Color
    let dataBlue: Color
    var language: AppLanguage = .en
    var locale: Locale = .current
    var units: UnitProfile = .metric
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        let mass = max(bodyMassKg, 0.001)
        let f0Rel = profile.f0N / mass
        let optIntercepts: (f0Rel: Double, v0: Double)? = {
            guard let pmax = profile.pmaxW, let sfvOpt = profile.sfvOptNsPerM,
                  pmax.isFinite, pmax > 0, sfvOpt.isFinite, sfvOpt > 0 else { return nil }
            let f0Opt = 2.0 * (pmax * sfvOpt).squareRoot() / mass
            let v0Opt = 2.0 * (pmax / sfvOpt).squareRoot()
            guard f0Opt.isFinite, v0Opt.isFinite, f0Opt > 0, v0Opt > 0 else { return nil }
            return (f0Opt, v0Opt)
        }()

        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            Canvas { context, size in
                let leftPad: CGFloat = 42
                let bottomPad: CGFloat = 28
                let topPad: CGFloat = 14
                let rightPad: CGFloat = 14
                let plot = CGRect(
                    x: leftPad,
                    y: topPad,
                    width: max(1, size.width - leftPad - rightPad),
                    height: max(1, size.height - topPad - bottomPad)
                )

                let maxPointV = points.map(\.velocityMps).max() ?? profile.vMaxMps
                let maxPointF = points.map { $0.forceN / mass }.max() ?? (profile.fMaxN / mass)
                let xMax = max(max(profile.v0Mps ?? maxPointV, maxPointV, optIntercepts?.v0 ?? 0) * 1.12, 0.5)
                let yMax = max(max(max(f0Rel, 0), maxPointF, optIntercepts?.f0Rel ?? 0) * 1.15, 1.0)
                guard xMax > 0, yMax > 0 else { return }

                func x(_ v: Double) -> CGFloat { plot.minX + CGFloat(v / xMax) * plot.width }
                func y(_ f: Double) -> CGFloat { plot.maxY - CGFloat(f / yMax) * plot.height }

                // Subtle gridlines + ticks (4 steps).
                for i in 0...4 {
                    let frac = Double(i) / 4.0
                    let yVal = yMax * frac
                    let py = y(yVal)
                    var hGrid = Path()
                    hGrid.move(to: CGPoint(x: plot.minX, y: py))
                    hGrid.addLine(to: CGPoint(x: plot.maxX, y: py))
                    context.stroke(hGrid, with: .color(theme.outlineVariant.opacity(i == 0 ? 0.75 : 0.3)), lineWidth: i == 0 ? 1 : 0.7)
                    context.draw(
                        Text(verbatim: yVal.formatted(.number.precision(.fractionLength(0)).locale(locale)))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(theme.onSurfaceVariant),
                        at: CGPoint(x: plot.minX - 6, y: py),
                        anchor: .trailing
                    )

                    let xVal = xMax * frac
                    let px = x(xVal)
                    if i > 0 {
                        var vGrid = Path()
                        vGrid.move(to: CGPoint(x: px, y: plot.minY))
                        vGrid.addLine(to: CGPoint(x: px, y: plot.maxY))
                        context.stroke(vGrid, with: .color(theme.outlineVariant.opacity(0.25)), lineWidth: 0.6)
                    }
                    context.draw(
                        Text(verbatim: xVal.formatted(.number.precision(.fractionLength(1)).locale(locale)))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(theme.onSurfaceVariant),
                        at: CGPoint(x: px, y: plot.maxY + 8),
                        anchor: .top
                    )
                }

                // Y axis line.
                var yAxis = Path()
                yAxis.move(to: CGPoint(x: plot.minX, y: plot.minY))
                yAxis.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                context.stroke(yAxis, with: .color(theme.outlineVariant.opacity(0.75)), lineWidth: 1)

                context.drawLayer { layer in
                    layer.clip(to: Path(plot.insetBy(dx: -2, dy: -2)))

                    // Optimal reference slope (Sfv_opt).
                    if let opt = optIntercepts {
                        var optLine = Path()
                        optLine.move(to: CGPoint(x: x(0), y: y(opt.f0Rel)))
                        optLine.addLine(to: CGPoint(x: x(opt.v0), y: y(0)))
                        layer.stroke(
                            optLine,
                            with: .color(theme.positive.opacity(0.85)),
                            style: StrokeStyle(lineWidth: 2, dash: [5, 5])
                        )
                    }

                    // Athlete OLS line.
                    var line = Path()
                    if let v0 = profile.v0Mps {
                        line.move(to: CGPoint(x: x(0), y: y(f0Rel)))
                        line.addLine(to: CGPoint(x: x(v0), y: y(0)))
                    } else {
                        let fAtMin = (profile.f0N - profile.sfvNsPerM * profile.vMinMps) / mass
                        let fAtMax = (profile.f0N - profile.sfvNsPerM * profile.vMaxMps) / mass
                        line.move(to: CGPoint(x: x(profile.vMinMps), y: y(fAtMin)))
                        line.addLine(to: CGPoint(x: x(profile.vMaxMps), y: y(fAtMax)))
                    }
                    layer.stroke(line, with: .color(dataBlue), lineWidth: 2.4)
                }

                // Data points + non-overlapping load tags (decimals preserved when fractional).
                let sortedPoints = points.sorted { $0.velocityMps < $1.velocityMps }
                var lastLabelX: CGFloat?
                var placeAbove = true
                for point in sortedPoints {
                    let center = CGPoint(x: x(point.velocityMps), y: y(point.forceN / mass))
                    let dot = Path(ellipseIn: CGRect(x: center.x - 5.5, y: center.y - 5.5, width: 11, height: 11))
                    context.fill(dot, with: .color(accent))
                    context.stroke(dot, with: .color(theme.surface), lineWidth: 1.5)
                    if let prevX = lastLabelX, abs(center.x - prevX) < 28 {
                        placeAbove.toggle()
                    } else {
                        placeAbove = true
                    }
                    lastLabelX = center.x
                    let addedKg = max(0, point.totalMassKg - bodyMassKg)
                    let addedDisplay = MeasurementPresentation.mass(addedKg, as: units.mass)
                    let isWhole = abs(addedDisplay - addedDisplay.rounded()) < 0.05
                    let tag = "+\(addedDisplay.formatted(.number.precision(.fractionLength(isWhole ? 0 : 1)).locale(locale)))"
                    let tagX = min(max(center.x, plot.minX + 16), plot.maxX - 16)
                    let tagY = placeAbove
                        ? max(plot.minY + 10, center.y - 9)
                        : min(plot.maxY - 12, center.y + 9)
                    context.draw(
                        Text(verbatim: tag).font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundColor(theme.onSurfaceVariant),
                        at: CGPoint(x: tagX, y: tagY),
                        anchor: placeAbove ? .bottom : .top
                    )
                }
            }
            .frame(height: 230)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: OpenJumpSpacing.md) {
                    legendItem(color: dataBlue, dashed: false, label: AppText.string("fvp.chart.legend.athlete", language: language))
                    if optIntercepts != nil {
                        legendItem(color: theme.positive, dashed: true, label: AppText.string("fvp.chart.legend.optimal", language: language))
                    }
                }
                Text(AppText.string("fvp.chart.axisFV", language: language))
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
    }

    private func legendItem(color: Color, dashed: Bool, label: String) -> some View {
        HStack(spacing: 4) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 2))
                p.addLine(to: CGPoint(x: 16, y: 2))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : []))
            .frame(width: 16, height: 4)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(theme.onSurfaceVariant)
        }
    }
}

struct FvpChartPV: View {
    let points: [FvpConditionPoint]
    let profile: FvpProfileResult
    let bodyMassKg: Double
    let accent: Color
    let dataBlue: Color
    var language: AppLanguage = .en
    var locale: Locale = .current
    var units: UnitProfile = .metric
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        let mass = max(bodyMassKg, 0.001)
        let f0Rel = profile.f0N / mass
        let sfvRel = profile.sfvNsPerM / mass
        let pmaxRel = profile.pmaxW.map { $0 / mass }

        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            Canvas { context, size in
                let leftPad: CGFloat = 42
                let bottomPad: CGFloat = 28
                let topPad: CGFloat = 16
                let rightPad: CGFloat = 14
                let plot = CGRect(
                    x: leftPad,
                    y: topPad,
                    width: max(1, size.width - leftPad - rightPad),
                    height: max(1, size.height - topPad - bottomPad)
                )

                let observedMaxPower = points.map { $0.powerW / mass }.filter(\.isFinite).max() ?? 0
                let xMax = max(profile.v0Mps ?? profile.vMaxMps * 1.2, profile.vMaxMps * 1.08)
                let yMax = max(max(pmaxRel ?? f0Rel * profile.vMaxMps / 4, observedMaxPower) * 1.18, 0.001)
                guard xMax > 0 else { return }

                func x(_ v: Double) -> CGFloat { plot.minX + CGFloat(v / xMax) * plot.width }
                func y(_ p: Double) -> CGFloat { plot.maxY - CGFloat(max(p, 0) / yMax) * plot.height }

                for i in 0...4 {
                    let frac = Double(i) / 4.0
                    let yVal = yMax * frac
                    let py = y(yVal)
                    var hGrid = Path()
                    hGrid.move(to: CGPoint(x: plot.minX, y: py))
                    hGrid.addLine(to: CGPoint(x: plot.maxX, y: py))
                    context.stroke(hGrid, with: .color(theme.outlineVariant.opacity(i == 0 ? 0.75 : 0.3)), lineWidth: i == 0 ? 1 : 0.7)
                    context.draw(
                        Text(verbatim: yVal.formatted(.number.precision(.fractionLength(0)).locale(locale)))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(theme.onSurfaceVariant),
                        at: CGPoint(x: plot.minX - 6, y: py),
                        anchor: .trailing
                    )

                    let xVal = xMax * frac
                    let px = x(xVal)
                    if i > 0 {
                        var vGrid = Path()
                        vGrid.move(to: CGPoint(x: px, y: plot.minY))
                        vGrid.addLine(to: CGPoint(x: px, y: plot.maxY))
                        context.stroke(vGrid, with: .color(theme.outlineVariant.opacity(0.25)), lineWidth: 0.6)
                    }
                    context.draw(
                        Text(verbatim: xVal.formatted(.number.precision(.fractionLength(1)).locale(locale)))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(theme.onSurfaceVariant),
                        at: CGPoint(x: px, y: plot.maxY + 8),
                        anchor: .top
                    )
                }

                var yAxis = Path()
                yAxis.move(to: CGPoint(x: plot.minX, y: plot.minY))
                yAxis.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                context.stroke(yAxis, with: .color(theme.outlineVariant.opacity(0.75)), lineWidth: 1)

                let isPhysical = (profile.v0Mps != nil && sfvRel > 0 && f0Rel > 0)
                context.drawLayer { layer in
                    layer.clip(to: Path(plot))
                    if isPhysical {
                        var curve = Path()
                        let steps = 56
                        for i in 0...steps {
                            let v = xMax * Double(i) / Double(steps)
                            let p = max((f0Rel - sfvRel * v) * v, 0)
                            let pt = CGPoint(x: x(v), y: y(p))
                            if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
                        }
                        layer.stroke(curve, with: .color(dataBlue), lineWidth: 2.4)
                    }

                    if isPhysical, let v0 = profile.v0Mps, let pmaxRel, pmaxRel.isFinite {
                        let peak = CGPoint(x: x(v0 / 2), y: y(pmaxRel))
                        var drop = Path()
                        drop.move(to: peak)
                        drop.addLine(to: CGPoint(x: peak.x, y: plot.maxY))
                        layer.stroke(drop, with: .color(accent.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                        let dot = Path(ellipseIn: CGRect(x: peak.x - 6, y: peak.y - 6, width: 12, height: 12))
                        layer.fill(dot, with: .color(accent))
                        layer.stroke(dot, with: .color(theme.surface), lineWidth: 1.5)
                        layer.draw(
                            Text(verbatim: "Pmax").font(.system(size: 9, weight: .bold)).foregroundColor(accent),
                            at: CGPoint(x: peak.x, y: max(plot.minY + 8, peak.y - 10)),
                            anchor: .bottom
                        )
                    }
                }

                for point in points {
                    let center = CGPoint(x: x(point.velocityMps), y: y(point.powerW / mass))
                    let dot = Path(ellipseIn: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
                    context.fill(dot, with: .color(theme.onSurface))
                    context.stroke(dot, with: .color(theme.surface), lineWidth: 1.2)
                }
            }
            .frame(height: 230)

            VStack(alignment: .leading, spacing: 4) {
                Text(AppText.string("fvp.chart.legend.pmax", language: language))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                Text(AppText.string("fvp.chart.axisPV", language: language))
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
    }
}
#endif
