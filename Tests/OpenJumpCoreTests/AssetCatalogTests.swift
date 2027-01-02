import XCTest
@testable import OpenJumpCore

/// Slice 7D: the Android asset reuse is complete on disk — every catalog
/// avatar ships as `.webp`, brand marks and demo media are bundled, and
/// all 14 localizations exist. Root is derived from `#filePath` so the
/// test runs identically on Linux and macOS.
final class AssetCatalogTests: XCTestCase {
    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests/OpenJumpCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // package root
    }

    private var resources: URL {
        packageRoot.appendingPathComponent("Sources/OpenJumpApple/Resources", isDirectory: true)
    }

    func testEveryCatalogAvatarExistsAsWebp() {
        let images = resources.appendingPathComponent("Images", isDirectory: true)
        let keys = AthleteAvatarCatalog.options.map(\.key)
        for key in keys {
            XCTAssertEqual(AthleteAvatarCatalog.resolve(key)?.key, key)
            let url = images.appendingPathComponent("\(key).webp")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "missing avatar webp: \(key)")
        }
    }

    func testBrandAndIllustrationAssetsExist() {
        let images = resources.appendingPathComponent("Images", isDirectory: true)
        let required = [
            "ic_openjump_logo.png", "ic_launcher_foreground.png",
            "cmj_male.webp", "squat_jump_male.webp", "abalakov_jump_male.webp",
            "drop_jump_male.webp", "unilateral_left_male.webp", "unilateral_right_male.webp",
            "horizontal_jump_male.webp", "angle_free_video.webp",
            "demo_cmj_preview.webp", "demo_encoder_squat_preview.webp", "demo_encoder_pullup_preview.webp",
        ]
        for name in required {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: images.appendingPathComponent(name).path),
                "missing asset: \(name)"
            )
        }
        let appIcon = packageRoot.appendingPathComponent("Resources/AppIcon.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: appIcon.path), "missing AppIcon.png")
        let xcassetsIcon = packageRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
        let xcassetsContents = packageRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/Contents.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: xcassetsIcon.path), "missing Assets.xcassets AppIcon.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: xcassetsContents.path), "missing Assets.xcassets Contents.json")
    }

    func testRawDemoFilesExistWithContent() {
        let raw = resources.appendingPathComponent("Raw", isDirectory: true)
        for name in ["demo_cmj_sample.mp4", "demo_encoder_squat_sample.mp4", "demo_encoder_pullup_sample.mp4", "gpl_3_0.txt"] {
            let url = raw.appendingPathComponent(name)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            XCTAssertGreaterThan(size, 0, "missing or empty raw file: \(name)")
        }
    }

    func testAllFourteenLocalizationsExist() {
        for language in ["en", "es", "es-419", "de", "fr", "it", "pt-BR", "pt-PT", "tr", "pl", "ja", "ko", "hi", "zh-Hans"] {
            let url = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "missing localization: \(language)")
        }
    }

    func testPrivacyManifestExistsAndDeclaresRequiredReasonAPIs() throws {
        let url = packageRoot.appendingPathComponent("Config/PrivacyInfo.xcprivacy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "missing PrivacyInfo.xcprivacy")
        let data = try Data(contentsOf: url)
        var format: PropertyListSerialization.PropertyListFormat = .xml
        let raw = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        let dict = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(dict["NSPrivacyTracking"] as? Bool, false)
        let collected = try XCTUnwrap(dict["NSPrivacyCollectedDataTypes"] as? [Any])
        XCTAssertTrue(collected.isEmpty)
        let apiTypes = try XCTUnwrap(dict["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let reasonsByCategory = Dictionary(uniqueKeysWithValues: apiTypes.compactMap { entry -> (String, Set<String>)? in
            guard let category = entry["NSPrivacyAccessedAPIType"] as? String,
                  let reasons = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] else { return nil }
            return (category, Set(reasons))
        })
        XCTAssertTrue(reasonsByCategory["NSPrivacyAccessedAPICategoryUserDefaults"]?.contains("CA92.1") == true)
        XCTAssertTrue(reasonsByCategory["NSPrivacyAccessedAPICategoryFileTimestamp"]?.contains("C617.1") == true)
        XCTAssertTrue(reasonsByCategory["NSPrivacyAccessedAPICategorySystemBootTime"]?.contains("35F9.1") == true)
    }
}
