import XCTest
@testable import OpenJumpCore

/// Slice 6A viewport mapping: aspect-fit rects, image↔canvas round-trips
/// under zoom/pan, clamping, hit-testing (radius, visibility, reverse
/// tie-break) and the clinical preset catalog.
final class AngleViewportTransformTests: XCTestCase {
    private func geometry(width: Int = 1920, height: Int = 1080) -> VideoPresentationGeometry {
        try! VideoPresentationGeometry(width: width, height: height)
    }

    private func point(_ x: Double, _ y: Double) -> AnglePoint { AnglePoint(x: x, y: y) }

    func testFittedRectPortraitAndLandscape() {
        // Landscape image in a square canvas: full width, letterboxed vertically.
        let landscape = AngleViewportTransform.fittedRect(
            image: geometry(), canvasWidth: 400, canvasHeight: 400
        )
        XCTAssertEqual(landscape.width, 400, accuracy: 1e-9)
        XCTAssertEqual(landscape.height, 225, accuracy: 1e-9)
        XCTAssertEqual(landscape.x, 0, accuracy: 1e-9)
        XCTAssertEqual(landscape.y, 87.5, accuracy: 1e-9)

        // Portrait image in a square canvas: full height, pillarboxed.
        let portrait = AngleViewportTransform.fittedRect(
            image: geometry(width: 1080, height: 1920), canvasWidth: 400, canvasHeight: 400
        )
        XCTAssertEqual(portrait.height, 400, accuracy: 1e-9)
        XCTAssertEqual(portrait.width, 225, accuracy: 1e-9)
        XCTAssertEqual(portrait.x, 87.5, accuracy: 1e-9)
        XCTAssertEqual(portrait.y, 0, accuracy: 1e-9)

        // Exact fit and degenerate canvas.
        let exact = AngleViewportTransform.fittedRect(
            image: geometry(), canvasWidth: 1920, canvasHeight: 1080
        )
        XCTAssertEqual(exact.width, 1920, accuracy: 0)
        XCTAssertEqual(exact.height, 1080, accuracy: 0)
        let degenerate = AngleViewportTransform.fittedRect(
            image: geometry(), canvasWidth: 0, canvasHeight: 400
        )
        XCTAssertEqual(degenerate.width, 0, accuracy: 0)
    }

    func testRoundTripAtZoom1AndZoomedPanned() {
        let plain = AngleViewportTransform(
            geometry: geometry(), canvasWidth: 800, canvasHeight: 600
        )
        for imagePoint in [point(0, 0), point(1920, 1080), point(960, 540), point(123.4, 876.5)] {
            let canvasPoint = plain.imageToCanvas(imagePoint)
            let back = plain.canvasToImage(canvasPoint, clampToImage: false)
            XCTAssertEqual(back?.x ?? .nan, imagePoint.x, accuracy: 1e-9)
            XCTAssertEqual(back?.y ?? .nan, imagePoint.y, accuracy: 1e-9)
        }

        let zoomed = AngleViewportTransform(
            geometry: geometry(), canvasWidth: 800, canvasHeight: 600,
            zoom: 2.5, panX: 40, panY: -30
        )
        for imagePoint in [point(0, 0), point(1920, 0), point(0, 1080), point(960, 540)] {
            let back = zoomed.canvasToImage(zoomed.imageToCanvas(imagePoint), clampToImage: false)
            XCTAssertEqual(back?.x ?? .nan, imagePoint.x, accuracy: 1e-9)
            XCTAssertEqual(back?.y ?? .nan, imagePoint.y, accuracy: 1e-9)
        }
    }

    func testCanvasToImageClampsAndRejectsDegenerate() {
        let transform = AngleViewportTransform(geometry: geometry(), canvasWidth: 400, canvasHeight: 400)
        // Far outside bottom-right clamps to the last valid pixel.
        let clamped = transform.canvasToImage(point(10_000, 10_000))
        XCTAssertEqual(clamped?.x ?? .nan, 1919.0, accuracy: 0)
        XCTAssertEqual(clamped?.y ?? .nan, 1079.0, accuracy: 0)
        // Without clamping the raw mapping is returned.
        let raw = transform.canvasToImage(point(10_000, 10_000), clampToImage: false)
        XCTAssertGreaterThan(raw?.x ?? 0, 1920)
        // Non-finite input is rejected.
        XCTAssertNil(transform.canvasToImage(point(.nan, 0)))
        XCTAssertNil(transform.canvasToImage(point(0, .infinity)))
        // Degenerate canvas rejects everything.
        let degenerate = AngleViewportTransform(geometry: geometry(), canvasWidth: 0, canvasHeight: 0)
        XCTAssertNil(degenerate.canvasToImage(point(10, 10)))
    }

    func testZoomAndPanClamping() {
        XCTAssertEqual(AngleViewportTransform.clampedZoom(0.5), 1.0)
        XCTAssertEqual(AngleViewportTransform.clampedZoom(2.0), 2.0)
        XCTAssertEqual(AngleViewportTransform.clampedZoom(99), 6.0)
        XCTAssertEqual(AngleViewportTransform.clampedZoom(.nan), 1.0)
        XCTAssertEqual(AngleViewportTransform.clampedZoom(.infinity), 1.0)

        let transform = AngleViewportTransform(
            geometry: geometry(), canvasWidth: 800, canvasHeight: 600,
            zoom: 99, panX: 100_000, panY: -100_000
        )
        XCTAssertEqual(transform.zoom, 6.0)
        // Fitted rect is 800x450; limits are half the zoomed size.
        XCTAssertEqual(transform.panX, 800.0 * 6.0 / 2, accuracy: 1e-9)
        XCTAssertEqual(transform.panY, -450.0 * 6.0 / 2, accuracy: 1e-9)
        XCTAssertEqual(transform.canvasToImage(point(400, 300), clampToImage: false)?.x ?? .nan, 0, accuracy: 1e-9)

        let noPan = AngleViewportTransform(
            geometry: geometry(), canvasWidth: 800, canvasHeight: 600, panX: .nan, panY: .infinity
        )
        XCTAssertEqual(noPan.panX, 0)
        XCTAssertEqual(noPan.panY, 0)
    }

    func testHitTestRadiusVisibilityAndReverseTieBreak() throws {
        let transform = AngleViewportTransform(geometry: geometry(width: 1000, height: 1000), canvasWidth: 1000, canvasHeight: 1000)
        func angle(_ id: Int64, name: String, visible: Bool, a: AnglePoint) throws -> Angle {
            try Angle(
                id: AngleId(uncheckedValue: id), name: name, colorArgb: 0, visible: visible,
                markers: AngleMarkers(a: a, b: point(500, 500), c: point(500, 800))
            )
        }
        let first = try angle(1, name: "First", visible: true, a: point(100, 500))
        let second = try angle(2, name: "Second", visible: true, a: point(100, 500))
        let hidden = try angle(3, name: "Hidden", visible: false, a: point(100, 500))
        let canvasA = transform.imageToCanvas(point(100, 500))

        // Exact tie at the same marker: last drawn (second) wins.
        let hit = transform.hitTest(markers: [first, second], atCanvasPoint: canvasA, radiusPt: 28)
        XCTAssertEqual(hit?.angleId.value, 2)
        XCTAssertEqual(hit?.marker, .a)
        // Hidden angles are skipped unless included.
        let hiddenHit = transform.hitTest(markers: [first, hidden], atCanvasPoint: canvasA, radiusPt: 28, includeHidden: true)
        XCTAssertEqual(hiddenHit?.angleId.value, 3)
        let visibleOnly = transform.hitTest(markers: [first, hidden], atCanvasPoint: canvasA, radiusPt: 28)
        XCTAssertEqual(visibleOnly?.angleId.value, 1)
        // Outside radius misses; nearer marker beats list order.
        XCTAssertNil(transform.hitTest(markers: [first], atCanvasPoint: point(100, 700), radiusPt: 28))
        let nearB = transform.imageToCanvas(point(500, 500))
        XCTAssertEqual(transform.hitTest(markers: [first, second], atCanvasPoint: nearB, radiusPt: 28)?.marker, .b)
        XCTAssertNil(transform.hitTest(markers: [], atCanvasPoint: canvasA, radiusPt: 28))
    }

    func testClinicalPresetsCatalog() {
        XCTAssertEqual(AngleClinicalPreset.allCases.count, 13)
        XCTAssertEqual(AngleClinicalPreset.direct.formula, .direct)
        XCTAssertEqual(AngleClinicalPreset.direct.autoAxis, .none)
        XCTAssertEqual(AngleClinicalPreset.kneeFlexion.formula, .supplementary180)
        XCTAssertEqual(AngleClinicalPreset.kneeExtensionSigned.formula, .kneeExtensionSigned)
        XCTAssertEqual(AngleClinicalPreset.modifiedThomasSigned.formula, .modifiedThomasSigned)
        XCTAssertEqual(AngleClinicalPreset.modifiedThomasSigned.autoAxis, .horizontalTowardC)
        XCTAssertEqual(AngleClinicalPreset.hipFlexion.autoAxis, .horizontalTowardC)
        XCTAssertEqual(AngleClinicalPreset.shoulderFlexion.autoAxis, .verticalDown)
        XCTAssertEqual(AngleClinicalPreset.shoulderAbduction.autoAxis, .verticalDown)
        XCTAssertEqual(AngleClinicalPreset.anklePlantarflexion.formula, .excessOver90)
        XCTAssertEqual(AngleClinicalPreset.ankleDorsiflexion.formula, .deficitBelow90)
        for preset in AngleClinicalPreset.allCases {
            XCTAssertEqual(preset.id, preset.rawValue)
            XCTAssertEqual(preset.titleKey, "angles.preset.\(preset.rawValue)")
        }
    }

    func testAnchoredPinchKeepsFocalPixelStationary() {
        let geo = geometry(width: 1000, height: 1000)
        let before = AngleViewportTransform(geometry: geo, canvasWidth: 400, canvasHeight: 400)
        let focalCanvas = point(100, 120)
        let focalImage = before.canvasToImage(focalCanvas, clampToImage: false)!

        let result = AngleViewportTransform.anchoredPinch(
            startZoom: 1.0,
            proposedZoom: 2.5,
            startPanX: 0,
            startPanY: 0,
            startFocalX: focalCanvas.x,
            startFocalY: focalCanvas.y,
            currentFocalX: focalCanvas.x,
            currentFocalY: focalCanvas.y,
            fitted: before.fittedRect
        )
        let after = AngleViewportTransform(
            geometry: geo,
            canvasWidth: 400,
            canvasHeight: 400,
            zoom: result.zoom,
            panX: result.panX,
            panY: result.panY
        )
        let mappedAfter = after.imageToCanvas(focalImage)
        XCTAssertEqual(mappedAfter.x, focalCanvas.x, accuracy: 1e-6)
        XCTAssertEqual(mappedAfter.y, focalCanvas.y, accuracy: 1e-6)
    }

    func testAnchoredPinchTracksMovingCentroid() {
        let geo = geometry(width: 1000, height: 1000)
        let before = AngleViewportTransform(geometry: geo, canvasWidth: 400, canvasHeight: 400)
        let startFocal = point(120, 140)
        let movedFocal = point(170, 165)
        let focalImage = before.canvasToImage(startFocal, clampToImage: false)!

        let result = AngleViewportTransform.anchoredPinch(
            startZoom: 1.0,
            proposedZoom: 2.0,
            startPanX: 0,
            startPanY: 0,
            startFocalX: startFocal.x,
            startFocalY: startFocal.y,
            currentFocalX: movedFocal.x,
            currentFocalY: movedFocal.y,
            fitted: before.fittedRect
        )
        let after = AngleViewportTransform(
            geometry: geo,
            canvasWidth: 400,
            canvasHeight: 400,
            zoom: result.zoom,
            panX: result.panX,
            panY: result.panY
        )
        let mappedAfter = after.imageToCanvas(focalImage)
        XCTAssertEqual(mappedAfter.x, movedFocal.x, accuracy: 1e-6)
        XCTAssertEqual(mappedAfter.y, movedFocal.y, accuracy: 1e-6)
    }

    func testAnchoredPinchSuccessiveZoomAndReset() {
        let geo = geometry(width: 1000, height: 1000)
        let zoomed1 = AngleViewportTransform(
            geometry: geo, canvasWidth: 400, canvasHeight: 400, zoom: 2.0, panX: 120, panY: -80
        )
        let focal = point(280, 110)
        let focalImage = zoomed1.canvasToImage(focal, clampToImage: false)!

        let step2 = AngleViewportTransform.anchoredPinch(
            startZoom: zoomed1.zoom,
            proposedZoom: 3.5,
            startPanX: zoomed1.panX,
            startPanY: zoomed1.panY,
            startFocalX: focal.x,
            startFocalY: focal.y,
            currentFocalX: focal.x,
            currentFocalY: focal.y,
            fitted: zoomed1.fittedRect
        )
        let zoomed2 = AngleViewportTransform(
            geometry: geo, canvasWidth: 400, canvasHeight: 400,
            zoom: step2.zoom, panX: step2.panX, panY: step2.panY
        )
        let mapped = zoomed2.imageToCanvas(focalImage)
        XCTAssertEqual(mapped.x, focal.x, accuracy: 1e-6)
        XCTAssertEqual(mapped.y, focal.y, accuracy: 1e-6)

        // Zooming back to <= 1.01 cleanly resets pan to origin.
        let reset = AngleViewportTransform.anchoredPinch(
            startZoom: zoomed2.zoom,
            proposedZoom: 1.0,
            startPanX: zoomed2.panX,
            startPanY: zoomed2.panY,
            startFocalX: focal.x,
            startFocalY: focal.y,
            currentFocalX: focal.x,
            currentFocalY: focal.y,
            fitted: zoomed2.fittedRect
        )
        XCTAssertEqual(reset.zoom, 1.0)
        XCTAssertEqual(reset.panX, 0.0)
        XCTAssertEqual(reset.panY, 0.0)
    }
}
