#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Builds a `VideoPreflightReport` from the metadata available before analysis.
enum VideoPreflightFactory {
    static func report(
        inspection: EncoderVideoTracker.VideoInspection,
        profile: VideoPreflightProfile
    ) -> VideoPreflightReport {
        let times = inspection.frameTimesUs
        let durationUs = VideoPreflightEvaluator.inclusiveFrameSpanUs(frameTimesUs: times)
            ?? inspection.durationUs
        return VideoPreflightEvaluator.evaluate(
            width: inspection.width,
            height: inspection.height,
            durationUs: durationUs,
            frameTimesUs: times,
            profile: profile
        )
    }

    static func report(
        manifest: JumpVideoManifest,
        profile: VideoPreflightProfile
    ) -> VideoPreflightReport {
        let times = manifest.frames.map(\.ptsUs)
        return VideoPreflightEvaluator.evaluate(
            width: manifest.presentationWidth,
            height: manifest.presentationHeight,
            durationUs: VideoPreflightEvaluator.inclusiveFrameSpanUs(frameTimesUs: times) ?? 0,
            frameTimesUs: times,
            profile: profile
        )
    }
}

/// Pre-analysis video quality report sheet. Shows metadata metrics, tri-state
/// status (clean / checks / blocked) and localized findings. The report is
/// advisory: callers remain responsible for deciding whether blockers block
/// analysis or require confirmation.
struct VideoPreflightSheet: View {
    let report: VideoPreflightReport
    let language: AppLanguage
    let locale: Locale

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    summaryCard
                    metricsCard
                    findingsCard
                    Text(AppText.string("preflight.disclaimer", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("preflight.disclaimer")
                    OpenJumpPrimaryButton(
                        title: AppText.string("common.close", language: language),
                        systemImage: "checkmark"
                    ) {
                        dismiss()
                    }
                    .accessibilityIdentifier("preflight.close")
                }
                .padding(OpenJumpSpacing.lg)
                .foregroundStyle(theme.onSurface)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("preflight.title", language: language))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .accessibilityIdentifier("preflight.toolbarClose")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("preflight.sheet")
    }

    private var summaryCard: some View {
        let statusColor: Color = {
            switch report.status {
            case .clean: return theme.positive
            case .checks: return theme.warning
            case .blocked: return theme.error
            }
        }()
        let statusIcon: String = {
            switch report.status {
            case .clean: return "checkmark.shield.fill"
            case .checks: return "exclamationmark.triangle.fill"
            case .blocked: return "exclamationmark.octagon.fill"
            }
        }()
        let statusText = statusLabel(report.status)
        return HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            Image(systemName: statusIcon)
                .font(.title2)
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(statusText)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(AppText.string(
                    report.profile == .jump ? "preflight.profile.jump" : "preflight.profile.encoder",
                    language: language
                ))
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                if report.hasIssues {
                    Text(formatted(
                        AppText.string("preflight.counts", language: language),
                        report.blockers.count, report.warnings.count
                    ))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(statusColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(statusColor.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("preflight.title", language: language))
        .accessibilityValue(summaryAccessibilityValue(statusText: statusText))
        .accessibilityIdentifier("preflight.summary")
    }

    private var metricsCard: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible()), GridItem(.flexible())]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            metric(
                "preflight.metric.resolution", report.resolutionText,
                identifier: "preflight.resolution"
            )
            metric(
                "preflight.metric.frames", "\(report.frameCount)",
                identifier: "preflight.frames"
            )
            metric(
                "preflight.metric.fps",
                formatted(
                    "%@ \(AppText.string("preflight.unit.fps", language: language))",
                    formatted("%.1f", report.medianFps)
                ),
                identifier: "preflight.fps"
            )
            metric(
                "preflight.metric.duration",
                clockLabel(report.durationUs),
                identifier: "preflight.duration"
            )
            metric(
                "preflight.metric.maxGap",
                formatted(
                    "%@ \(AppText.string("preflight.unit.ms", language: language))",
                    formatted("%.0f", Double(report.maxGapUs) / 1000.0)
                ),
                identifier: "preflight.maxGap"
            )
            metric(
                "preflight.metric.irregular",
                "\(report.irregularIntervalCount)",
                identifier: "preflight.irregular"
            )
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ key: String, _ value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AppText.string(key, language: language))
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var findingsCard: some View {
        if report.findings.isEmpty {
            HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(theme.positive)
                    .accessibilityHidden(true)
                Text(AppText.string("preflight.ok", language: language))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(OpenJumpSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.positive.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("preflight.ok")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
                    findingRow(finding)
                }
            }
        }
    }

    private func findingRow(_ finding: VideoPreflightFinding) -> some View {
        let color = severityColor(finding.severity)
        return HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            Image(systemName: severityIcon(finding.severity))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(AppText.string(severityKey(finding.severity), language: language))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(color)
                Text(AppText.string("preflight.issue.\(finding.code.rawValue)", language: language))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = findingDetail(finding) {
                    Text(detail)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("preflight.finding.\(finding.code.rawValue)")
    }

    private func findingDetail(_ finding: VideoPreflightFinding) -> String? {
        switch finding.code {
        case .invalidDimensions:
            return nil
        case .tooFewFrames:
            return finding.count.map {
                formatted(AppText.string("preflight.detail.frames", language: language), $0)
            }
        case .nonMonotonicTimestamps:
            return finding.count.map {
                formatted(AppText.string("preflight.detail.backward", language: language), $0)
            }
        case .duplicateTimestamps:
            return finding.count.map {
                formatted(AppText.string("preflight.detail.duplicates", language: language), $0)
            }
        case .lowResolution:
            let measured = formatted("%.0f", finding.measured ?? 0)
            let threshold = formatted("%.0f", finding.threshold ?? 0)
            let key = finding.metric == .longSidePx
                ? "preflight.detail.longSide"
                : "preflight.detail.shortSide"
            return formatted(AppText.string(key, language: language), measured, threshold)
        case .lowFrameRate:
            let measured = formatted("%.1f", finding.measured ?? 0)
            let threshold = formatted("%.0f", finding.threshold ?? 0)
            return formatted(
                AppText.string("preflight.detail.frameRate", language: language),
                measured, threshold
            )
        case .shortDuration:
            return formatted(
                AppText.string("preflight.detail.shortDuration", language: language),
                formatted("%.2f", (finding.measured ?? 0) / 1_000_000.0),
                formatted("%.2f", (finding.threshold ?? 0) / 1_000_000.0)
            )
        case .longDuration:
            return formatted(
                AppText.string("preflight.detail.longDuration", language: language),
                formatted("%.2f", (finding.measured ?? 0) / 1_000_000.0),
                formatted("%.2f", (finding.threshold ?? 0) / 1_000_000.0)
            )
        case .irregularTimestamps:
            return finding.count.map {
                formatted(AppText.string("preflight.detail.irregular", language: language), $0)
            }
        case .largeGap:
            return formatted(
                AppText.string("preflight.detail.gap", language: language),
                formatted("%.0f", (finding.measured ?? 0) / 1000.0),
                formatted("%.0f", (finding.threshold ?? 0) / 1000.0)
            )
        }
    }

    private func statusLabel(_ status: VideoPreflightStatus) -> String {
        switch status {
        case .clean: return AppText.string("preflight.status.clean", language: language)
        case .checks: return AppText.string("preflight.status.checks", language: language)
        case .blocked: return AppText.string("preflight.status.blocked", language: language)
        }
    }

    private func summaryAccessibilityValue(statusText: String) -> String {
        var parts = [statusText]
        if report.hasIssues {
            parts.append(formatted(
                AppText.string("preflight.counts", language: language),
                report.blockers.count, report.warnings.count
            ))
        }
        parts.append(report.resolutionText)
        parts.append(clockLabel(report.durationUs))
        return parts.joined(separator: ", ")
    }

    private func severityKey(_ severity: VideoPreflightSeverity) -> String {
        switch severity {
        case .blocker: return "preflight.severity.blocker"
        case .warning: return "preflight.severity.warning"
        case .info: return "preflight.severity.info"
        }
    }

    private func severityIcon(_ severity: VideoPreflightSeverity) -> String {
        switch severity {
        case .blocker: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func severityColor(_ severity: VideoPreflightSeverity) -> Color {
        switch severity {
        case .blocker: return theme.error
        case .warning: return theme.warning
        case .info: return theme.primary
        }
    }

    /// Locale-aware `String(format:)` wrapper (decimal separators/grouping for
    /// numeric arguments while preserving positional `%d`/`%@` placeholders).
    private func formatted(_ format: String, _ args: CVarArg...) -> String {
        String(format: format, locale: locale, arguments: args)
    }

    /// Rounds to tenths *before* splitting minutes/seconds so 119.96 s renders
    /// as "2:00.0" rather than the invalid "1:60.0".
    private func clockLabel(_ us: Int64) -> String {
        let totalTenths = max(Int((Double(us) / 100_000.0).rounded()), 0)
        let minutes = totalTenths / 600
        let remainderTenths = totalTenths % 600
        let seconds = remainderTenths / 10
        let tenths = remainderTenths % 10
        if minutes > 0 {
            return formatted("%d:%02d.%d", minutes, seconds, tenths)
        }
        return formatted("%d.%d s", seconds, tenths)
    }
}
#endif
