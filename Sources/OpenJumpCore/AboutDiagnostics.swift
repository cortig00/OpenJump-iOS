import Foundation

public struct AppDiagnosticSnapshot: Equatable, Sendable {
    public let appVersion: String
    public let appBuild: String
    public let systemName: String
    public let systemVersion: String
    public let deviceModel: String

    public init(
        appVersion: String,
        appBuild: String,
        systemName: String,
        systemVersion: String,
        deviceModel: String
    ) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.systemName = systemName
        self.systemVersion = systemVersion
        self.deviceModel = deviceModel
    }
}

public struct DiagnosticLabels: Equatable, Sendable {
    public let app: String
    public let os: String
    public let device: String

    public init(app: String = "OpenJump", os: String = "OS", device: String = "Device") {
        self.app = app
        self.os = os
        self.device = device
    }
}

/// Pure About & support diagnostics helpers matching Android's `AboutContent.kt`.
/// Excludes donation links to stay compliant with App Store Guideline 3.1.1.
public enum AboutDiagnostics {
    public static let sourceURL = "https://github.com/cortig00/OpenJump-iOS"
    public static let issuesURL = "https://github.com/cortig00/OpenJump-iOS/issues"
    public static let publicPrivacyURL = "https://dust-pot-4a1.notion.site/OpenJump-Privacy-Policy-3d8cbe14085580569817ef2d5432bc07?pvs=74"
    public static let appStoreReviewURL = "https://apps.apple.com/app/id6850424731?action=write-review"
    public static let supportEmail = "openjump.app@gmail.com"

    private static let allowedURLs: Set<String> = [sourceURL, issuesURL, publicPrivacyURL, appStoreReviewURL]
    private static let allowedHosts: Set<String> = ["github.com", "dust-pot-4a1.notion.site", "apps.apple.com"]

    public static func isAllowedExternalURL(_ urlString: String) -> Bool {
        guard allowedURLs.contains(urlString),
              let components = URLComponents(string: urlString),
              components.scheme == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              let host = components.host?.lowercased(),
              allowedHosts.contains(host) else {
            return false
        }
        return true
    }

    public static func formatDiagnostics(
        _ snapshot: AppDiagnosticSnapshot,
        labels: DiagnosticLabels = DiagnosticLabels()
    ) -> String {
        let version = snapshot.appVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let build = snapshot.appBuild.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionLine: String
        if !version.isEmpty && !build.isEmpty {
            versionLine = "\(labels.app) \(version) (\(build))"
        } else if !version.isEmpty {
            versionLine = "\(labels.app) \(version)"
        } else {
            versionLine = labels.app
        }
        let sysName = snapshot.systemName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "iOS" : snapshot.systemName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sysVersion = snapshot.systemVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Unknown" : snapshot.systemVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = snapshot.deviceModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Unknown" : snapshot.deviceModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            versionLine,
            "\(labels.os): \(sysName) \(sysVersion)",
            "\(labels.device): \(model)",
        ].joined(separator: "\n")
    }

    public static func formatProblemReportBody(
        problemLabel: String,
        stepsLabel: String,
        expectedLabel: String,
        actualLabel: String,
        diagnosticsLabel: String,
        diagnostics: String
    ) -> String {
        "\(problemLabel):\r\n\r\n"
            + "\(stepsLabel):\r\n\r\n"
            + "\(expectedLabel):\r\n\r\n"
            + "\(actualLabel):\r\n\r\n"
            + "\(diagnosticsLabel):\r\n\(diagnostics)"
    }

    public static func problemReportMailtoURL(subject: String, body: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }

    /// Joins single hard-wrapped newlines into spaces while preserving blank-line
    /// paragraph breaks, headings, and indented lines so plain-text licenses
    /// wrap cleanly at any font size and Dynamic Type setting.
    public static func reflowPlainTextLicense(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var output: [String] = []
        var currentParagraph = ""

        func flushParagraph() {
            if !currentParagraph.isEmpty {
                output.append(currentParagraph)
                currentParagraph = ""
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
                if output.last != "" {
                    output.append("")
                }
                continue
            }
            let startsIndented = line.hasPrefix("  ") || line.hasPrefix("\t")
            let isShortHeading = trimmed.count <= 42 && !trimmed.hasSuffix(".") && !trimmed.hasSuffix(",") && !trimmed.hasSuffix(";")
                && (trimmed.allSatisfy { !$0.isLowercase } || trimmed.hasPrefix("Section ") || trimmed.hasPrefix("END OF TERMS"))
            if startsIndented || isShortHeading {
                flushParagraph()
                output.append(trimmed)
                continue
            }
            if currentParagraph.isEmpty {
                currentParagraph = trimmed
            } else {
                currentParagraph += " " + trimmed
            }
        }
        flushParagraph()
        while output.last == "" { output.removeLast() }
        while output.first == "" { output.removeFirst() }
        return output.joined(separator: "\n")
    }
}
