import XCTest
@testable import OpenJumpCore

final class GuideAthleteModelTests: XCTestCase {
    func testJumpSequencesMatchPlayerModelAndSupportLeg() throws {
        let images = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenJumpApple/Resources/Images")
        var artwork = Set<Data>()
        for jump in SavedProtocol.allCases {
            for model in GuideAthleteModel.allCases {
                let suffix = model.resolved(for: jump.rawValue).rawValue
                let left = model.jumpArtworkName(for: jump, sideIsLeft: true)
                let right = model.jumpArtworkName(for: jump, sideIsLeft: false)
                if jump == .unilateral || jump == .asymmetry {
                    XCTAssertEqual(left, "unilateral_left_\(suffix)")
                    XCTAssertEqual(right, "unilateral_right_\(suffix)")
                } else {
                    XCTAssertEqual(left, right)
                }
                for name in Set([left, right]) {
                    XCTAssertTrue(name.hasSuffix("_" + suffix))
                    let data = try Data(contentsOf: images.appendingPathComponent(name + ".webp"))
                    XCTAssertEqual(String(decoding: data.dropFirst(8).prefix(4), as: UTF8.self), "WEBP")
                    artwork.insert(data)
                }
            }
        }
        XCTAssertEqual(artwork.count, 14)
    }

    func testMixedMatchesAndroidAssignments() {
        let mixed = GuideAthleteModel.mixed
        XCTAssertEqual(SavedProtocol.allCases.filter { mixed.resolved(for: $0.rawValue) == .female },
                       [.cmj, .abalakov, .unilateral])
        XCTAssertEqual(mixed.resolved(for: "PLATE"), .female)
        XCTAssertEqual(mixed.resolved(for: "DISTANCE"), .male)
        XCTAssertEqual(mixed.resolved(for: "angle-squat"), .female)
        XCTAssertEqual(MobilityTest.allCases.filter { mixed.resolved(for: $0.rawValue) == .female }.count, 9)
    }

    func testEveryGuideHasBothModelsAndThemes() throws {
        let images = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenJumpApple/Resources/Images")
        for scene in MobilityTest.allCases.map(\.rawValue) + ["PLATE", "DISTANCE", "angle-squat"] {
            var imagesForScene = Set<Data>()
            for model in [GuideAthleteModel.male, .female] {
                XCTAssertEqual(model.resolved(for: scene), model)
                for dark in [true, false] {
                    let file = model.artworkName(for: scene, dark: dark) + ".webp"
                    let data = try Data(contentsOf: images.appendingPathComponent(file))
                    XCTAssertEqual(String(decoding: data[8..<12], as: UTF8.self), "WEBP")
                    imagesForScene.insert(data)
                }
            }
            XCTAssertEqual(imagesForScene.count, 4, scene)
        }
    }

    func testAnimatedGuideVideosExistForBothModelsAndThemes() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenJumpApple/Resources")
        for scene in ["PLATE", "DISTANCE", "angle-squat"] {
            var videosForScene = Set<Data>()
            for model in [GuideAthleteModel.male, .female] {
                for dark in [true, false] {
                    let file = model.artworkName(for: scene, dark: dark) + ".mp4"
                    let data = try Data(contentsOf: resources.appendingPathComponent(file))
                    XCTAssertGreaterThan(data.count, 8, file)
                    XCTAssertEqual(String(decoding: data[4..<8], as: UTF8.self), "ftyp", file)
                    videosForScene.insert(data)
                }
            }
            XCTAssertEqual(videosForScene.count, 4, scene)
        }
    }
}
