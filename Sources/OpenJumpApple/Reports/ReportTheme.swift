#if os(iOS)
import UIKit
import OpenJumpCore

/// Branding metadata attached to exported PDF reports. Kept strictly local
/// on-device (`UserDefaults` + private logo PNG).
struct ReportBranding: Equatable, Sendable {
    let organizationName: String
    let coachName: String
    let logoPNGData: Data?

    static let empty = ReportBranding(organizationName: "", coachName: "", logoPNGData: nil)

    var hasAnyIdentity: Bool {
        !organizationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !coachName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Persists an optional club/coach PNG logo (downscaled to max 512 px).
enum ReportBrandLogoStore {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("OpenJump", isDirectory: true)
            .appendingPathComponent("report-brand-logo.png")
    }

    static func loadData() -> Data? {
        try? Data(contentsOf: fileURL)
    }

    @discardableResult
    static func save(imageData: Data) throws -> Data {
        guard let image = UIImage(data: imageData),
              image.size.width > 0, image.size.height > 0 else {
            throw ReportError.invalidSnapshot
        }
        let maxEdge: CGFloat = 512
        let scale = min(1.0, maxEdge / max(image.size.width, image.size.height))
        let targetSize = CGSize(
            width: max(1, (image.size.width * scale).rounded()),
            height: max(1, (image.size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let png = resized.pngData() else { throw ReportError.pdfWriteFailed }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: fileURL, options: [.atomic, .completeFileProtection])
        return png
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// Print-calibrated design tokens shared by all OpenJump PDF reports.
struct ReportTheme {
    let colorblindMode: Bool
    let visualStyle: ReportVisualStyle

    init(colorblindMode: Bool, visualStyle: ReportVisualStyle = .modern) {
        self.colorblindMode = colorblindMode
        self.visualStyle = visualStyle
    }

    let heroBackground = UIColor(red: 0.055, green: 0.09, blue: 0.135, alpha: 1)
    let heroMutedText = UIColor(red: 0.72, green: 0.77, blue: 0.84, alpha: 1)
    let printHeroBackground = UIColor.white
    let brandHeroMutedText = UIColor(white: 1.0, alpha: 0.82)
    let mediaFrameBackground = UIColor(red: 0.08, green: 0.10, blue: 0.11, alpha: 1)

    var editorialHeroBackground: UIColor {
        colorblindMode
            ? UIColor(red: 0.941, green: 0.965, blue: 0.980, alpha: 1) // #F0F6FA
            : UIColor(red: 0.949, green: 0.969, blue: 0.961, alpha: 1) // #F2F7F5
    }

    var editorialHeroBorder: UIColor {
        colorblindMode
            ? UIColor(red: 0.808, green: 0.875, blue: 0.925, alpha: 1)
            : UIColor(red: 0.824, green: 0.878, blue: 0.855, alpha: 1)
    }

    var brandHeroBackground: UIColor {
        colorblindMode
            ? UIColor(red: 0.0, green: 0.294, blue: 0.459, alpha: 1) // #004B75
            : UIColor(red: 0.0, green: 0.341, blue: 0.286, alpha: 1) // #005749
    }
    let inkPrimary = UIColor(red: 0.067, green: 0.094, blue: 0.153, alpha: 1)
    let inkSecondary = UIColor(red: 0.294, green: 0.333, blue: 0.388, alpha: 1)
    let inkMuted = UIColor(red: 0.42, green: 0.46, blue: 0.51, alpha: 1)
    let surfaceCard = UIColor(red: 0.961, green: 0.969, blue: 0.980, alpha: 1)
    let surfaceAltRow = UIColor(red: 0.969, green: 0.976, blue: 0.988, alpha: 1)
    let border = UIColor(red: 0.86, green: 0.89, blue: 0.92, alpha: 1)
    let gridLine = UIColor(red: 0.89, green: 0.91, blue: 0.94, alpha: 1)
    let white = UIColor.white

    /// Distinguishable 6-color series palette (Okabe-Ito in colorblind mode).
    func seriesColor(at index: Int) -> UIColor {
        let palette: [UIColor] = colorblindMode ? [
            UIColor(red: 0.00, green: 0.45, blue: 0.70, alpha: 1), // blue
            UIColor(red: 0.90, green: 0.62, blue: 0.00, alpha: 1), // orange
            UIColor(red: 0.00, green: 0.62, blue: 0.45, alpha: 1), // bluish green
            UIColor(red: 0.80, green: 0.47, blue: 0.65, alpha: 1), // reddish purple
            UIColor(red: 0.84, green: 0.37, blue: 0.00, alpha: 1), // vermilion
            UIColor(red: 0.34, green: 0.71, blue: 0.91, alpha: 1), // sky blue
        ] : [
            UIColor(red: 0.024, green: 0.431, blue: 0.369, alpha: 1), // athletic teal
            UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1), // royal blue
            UIColor(red: 0.851, green: 0.467, blue: 0.024, alpha: 1), // amber
            UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 1), // violet
            UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1), // crimson
            UIColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1), // cyan
        ]
        return palette[abs(index) % palette.count]
    }

    var accent: UIColor {
        colorblindMode
            ? UIColor(red: 0.00, green: 0.45, blue: 0.70, alpha: 1) // Okabe-Ito blue
            : UIColor(red: 0.024, green: 0.431, blue: 0.369, alpha: 1) // Athletic teal
    }

    var accentBright: UIColor {
        colorblindMode
            ? UIColor(red: 0.34, green: 0.71, blue: 0.91, alpha: 1) // Okabe-Ito sky blue
            : UIColor(red: 0.22, green: 0.76, blue: 0.65, alpha: 1)
    }

    var positive: UIColor {
        colorblindMode
            ? UIColor(red: 0.00, green: 0.62, blue: 0.45, alpha: 1)
            : UIColor(red: 0.05, green: 0.56, blue: 0.39, alpha: 1)
    }

    var warning: UIColor {
        colorblindMode
            ? UIColor(red: 0.90, green: 0.62, blue: 0.00, alpha: 1)
            : UIColor(red: 0.85, green: 0.52, blue: 0.04, alpha: 1)
    }

    var critical: UIColor {
        colorblindMode
            ? UIColor(red: 0.84, green: 0.37, blue: 0.00, alpha: 1) // Okabe-Ito vermilion
            : UIColor(red: 0.80, green: 0.18, blue: 0.20, alpha: 1)
    }

    func color(for tone: ReportTone) -> UIColor {
        switch tone {
        case .neutral: return inkSecondary
        case .accent: return accent
        case .positive: return positive
        case .warning: return warning
        case .critical: return critical
        }
    }

    func softBackground(for tone: ReportTone) -> UIColor {
        switch tone {
        case .neutral: return surfaceCard
        case .accent: return accent.withAlphaComponent(0.08)
        case .positive: return positive.withAlphaComponent(0.09)
        case .warning: return warning.withAlphaComponent(0.11)
        case .critical: return critical.withAlphaComponent(0.09)
        }
    }

    func statusInkOnDark(for tone: ReportTone) -> UIColor {
        switch tone {
        case .accent: return accentBright
        case .positive: return UIColor(red: 0.36, green: 0.88, blue: 0.66, alpha: 1)
        case .warning: return UIColor(red: 0.99, green: 0.80, blue: 0.35, alpha: 1)
        case .critical: return UIColor(red: 0.99, green: 0.54, blue: 0.50, alpha: 1)
        case .neutral: return UIColor(red: 0.82, green: 0.86, blue: 0.91, alpha: 1)
        }
    }

    func font(for style: ReportTextStyle) -> UIFont {
        switch style {
        case .title: return .systemFont(ofSize: 20, weight: .bold)
        case .subtitle: return .systemFont(ofSize: 10, weight: .regular)
        case .heading: return .systemFont(ofSize: 12.5, weight: .bold)
        case .body: return .systemFont(ofSize: 9.8, weight: .regular)
        case .caption: return .systemFont(ofSize: 8.5, weight: .regular)
        case .note: return .systemFont(ofSize: 8.8, weight: .regular)
        case .key: return .systemFont(ofSize: 9, weight: .semibold)
        case .value: return .monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        case .tableHeader: return .systemFont(ofSize: 8.4, weight: .bold)
        case .tableCell: return .monospacedDigitSystemFont(ofSize: 8.6, weight: .regular)
        }
    }
}
#endif
