import XCTest
@testable import OpenJumpCore

final class ShareCardPhotoLayoutTests: XCTestCase {
    func testPhotoRectsAreInsideMarginsAndCappedAtTwo() {
        let width = 1080.0
        let height = 1350.0
        let margin = width * 0.09
        let gap = width * 0.03
        let rects = ShareCardPhotoLayout.photoRects(
            count: 5, width: width, height: height, margin: margin, gap: gap
        )
        XCTAssertEqual(rects.count, 2)
        XCTAssertEqual(rects[0].x, margin, accuracy: 1e-9)
        XCTAssertEqual(rects[0].width, rects[1].width, accuracy: 1e-9)
        XCTAssertEqual(rects[1].x - (rects[0].x + rects[0].width), gap, accuracy: 1e-9)
        XCTAssertEqual(rects[1].x + rects[1].width, width - margin, accuracy: 1e-9)
        XCTAssertEqual(rects[0].y, height * 0.295, accuracy: 1e-9)
        XCTAssertEqual(rects[0].height, height * 0.13, accuracy: 1e-9)
        XCTAssertTrue(ShareCardPhotoLayout.photoRects(
            count: 0, width: width, height: height, margin: margin, gap: gap
        ).isEmpty)
        XCTAssertEqual(ShareCardPhotoLayout.photoRects(
            count: -3, width: width, height: height, margin: margin, gap: gap
        ).count, 0)

        // A single photo keeps one half-width slot centered, never stretched
        // across the full content width.
        let single = ShareCardPhotoLayout.photoRects(
            count: 1, width: width, height: height, margin: margin, gap: gap
        )
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single[0].width, rects[0].width, accuracy: 1e-9)
        XCTAssertEqual(single[0].x, (width - single[0].width) / 2, accuracy: 1e-9)
        XCTAssertLessThan(single[0].width, width - 2 * margin)
    }

    func testAspectFitLetterboxesPortraitAndLandscapeInsideCell() {
        let cell = ShareCardPhotoRect(x: 97.2, y: 398.25, width: 426.6, height: 175.5)
        // Portrait 405x720: full height, narrow centered image (no cropping).
        let portrait = ShareCardPhotoLayout.aspectFitRect(
            imageWidth: 405, imageHeight: 720, cell: cell
        )
        XCTAssertEqual(portrait.height, cell.height, accuracy: 1e-9)
        XCTAssertEqual(portrait.width, 405 * cell.height / 720, accuracy: 1e-9)
        XCTAssertEqual(portrait.x + portrait.width / 2, cell.x + cell.width / 2, accuracy: 1e-9)
        XCTAssertEqual(portrait.y, cell.y, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(portrait.x, cell.x)
        XCTAssertLessThanOrEqual(portrait.x + portrait.width, cell.x + cell.width + 1e-9)
        XCTAssertLessThan(portrait.width, cell.width * 0.3)

        // Landscape 720x405: full height is limiting (2.52:1 cell is wider
        // than 16:9), letterboxed horizontally within the cell.
        let landscape = ShareCardPhotoLayout.aspectFitRect(
            imageWidth: 720, imageHeight: 405, cell: cell
        )
        XCTAssertEqual(landscape.height, cell.height, accuracy: 1e-9)
        XCTAssertEqual(landscape.width, 720 * cell.height / 405, accuracy: 1e-9)
        XCTAssertLessThan(landscape.width, cell.width)
        XCTAssertEqual(landscape.x + landscape.width / 2, cell.x + cell.width / 2, accuracy: 1e-9)
        XCTAssertEqual(landscape.y, cell.y, accuracy: 1e-9)

        // Invalid dimensions return the cell unchanged.
        XCTAssertEqual(
            ShareCardPhotoLayout.aspectFitRect(imageWidth: 0, imageHeight: 720, cell: cell),
            cell
        )
    }

    func testEstimateRowsArePrioritizedWhenIncluded() {
        XCTAssertEqual(
            ShareCardPhotoLayout.orderedRowKinds(secondaryCount: 4, estimateCount: 2, includeEstimates: false),
            [.secondary, .secondary, .secondary, .secondary]
        )
        XCTAssertEqual(
            ShareCardPhotoLayout.orderedRowKinds(secondaryCount: 4, estimateCount: 2, includeEstimates: true),
            [.estimate, .estimate, .secondary, .secondary, .secondary, .secondary]
        )
        XCTAssertEqual(
            ShareCardPhotoLayout.orderedRowKinds(secondaryCount: 0, estimateCount: 2, includeEstimates: true),
            [.estimate, .estimate]
        )
        XCTAssertEqual(
            ShareCardPhotoLayout.orderedRowKinds(secondaryCount: 2, estimateCount: 0, includeEstimates: true),
            [.secondary, .secondary]
        )
        // With photos (3 visible rows) and 4 secondary + 1 estimate, the
        // estimate occupies the first visible row so the toggle is visible.
        let kinds = ShareCardPhotoLayout.orderedRowKinds(
            secondaryCount: 4, estimateCount: 1, includeEstimates: true
        )
        let visible = ShareCardPhotoLayout.visibleRowIndices(hasPhotos: true, totalRows: kinds.count)
        XCTAssertEqual(visible.map { kinds[$0] }, [.estimate, .secondary, .secondary])
    }

    func testPhotoBandDoesNotCollideWithShiftedHero() {
        for (width, height) in [(1080.0, 1350.0), (1080.0, 1920.0), (1080.0, 1080.0)] {
            let bandBottom = ShareCardPhotoLayout.bandBottomY(height: height)
            let heroValue = ShareCardPhotoLayout.heroCenterY(
                baseFraction: ShareCardPhotoLayout.baseHeroValueCenter,
                height: height,
                hasPhotos: true
            )
            let heroUnit = ShareCardPhotoLayout.heroCenterY(
                baseFraction: ShareCardPhotoLayout.baseHeroUnitCenter,
                height: height,
                hasPhotos: true
            )
            let heroName = ShareCardPhotoLayout.heroCenterY(
                baseFraction: ShareCardPhotoLayout.baseHeroNameCenter,
                height: height,
                hasPhotos: true
            )
            let firstRow = ShareCardPhotoLayout.rowCenterY(index: 0, height: height, hasPhotos: true)
            // Largest hero font is 0.17 × width; half a line is ~0.09 × width.
            // On 1:1 the top of the value line still clears the photo band.
            XCTAssertLessThanOrEqual(bandBottom, heroValue - height * 0.085, "\(width)x\(height)")
            XCTAssertLessThan(heroValue, heroUnit, "\(width)x\(height)")
            XCTAssertLessThan(heroUnit, heroName, "\(width)x\(height)")
            XCTAssertLessThan(heroName, firstRow, "\(width)x\(height)")
            XCTAssertLessThan(firstRow, height * ShareCardPhotoLayout.rowLimitFraction)
        }
    }

    func testVisibleRowsWithAndWithoutPhotos() {
        XCTAssertEqual(ShareCardPhotoLayout.visibleRowIndices(hasPhotos: false, totalRows: 5), [0, 1, 2, 3, 4])
        XCTAssertEqual(ShareCardPhotoLayout.visibleRowIndices(hasPhotos: false, totalRows: 9), [0, 1, 2, 3, 4])
        XCTAssertEqual(ShareCardPhotoLayout.visibleRowIndices(hasPhotos: false, totalRows: 0), [])
        XCTAssertEqual(ShareCardPhotoLayout.visibleRowIndices(hasPhotos: true, totalRows: 5), [0, 1, 2])
        XCTAssertEqual(ShareCardPhotoLayout.visibleRowIndices(hasPhotos: true, totalRows: 2), [0, 1])
        XCTAssertEqual(ShareCardPhotoLayout.visibleRowIndices(hasPhotos: true, totalRows: 0), [])
        for index in [0, 1, 2] {
            let y = ShareCardPhotoLayout.rowCenterY(index: index, height: 1350, hasPhotos: true)
            XCTAssertLessThan(y, 1350 * ShareCardPhotoLayout.rowLimitFraction)
        }
        // Without photos the 5th row still fits above the footer guard.
        let lastNoPhoto = ShareCardPhotoLayout.rowCenterY(index: 4, height: 1350, hasPhotos: false)
        XCTAssertLessThan(lastNoPhoto, 1350 * ShareCardPhotoLayout.rowLimitFraction)
        // Photo layout shifts hero down relative to text-only, and rows lower.
        XCTAssertGreaterThan(
            ShareCardPhotoLayout.heroCenterY(baseFraction: 0.42, height: 1350, hasPhotos: true),
            ShareCardPhotoLayout.heroCenterY(baseFraction: 0.42, height: 1350, hasPhotos: false)
        )
        XCTAssertGreaterThan(
            ShareCardPhotoLayout.rowCenterY(index: 0, height: 1350, hasPhotos: true),
            ShareCardPhotoLayout.rowCenterY(index: 0, height: 1350, hasPhotos: false)
        )
    }

    func testCropDrawRectFitFillFeetAndClamping() {
        let cell = ShareCardPhotoRect(x: 10, y: 20, width: 400, height: 200)
        let fit = ShareCardPhotoLayout.drawRect(imageWidth: 1080, imageHeight: 1920, cell: cell, crop: .fit)
        XCTAssertEqual(fit, ShareCardPhotoLayout.aspectFitRect(imageWidth: 1080, imageHeight: 1920, cell: cell))

        // Fill covers the entire cell with no empty bars.
        let fill = ShareCardPhotoLayout.drawRect(imageWidth: 1080, imageHeight: 1920, cell: cell, crop: .fillCenter)
        XCTAssertEqual(fill.width, cell.width, accuracy: 1e-9)
        XCTAssertGreaterThan(fill.height, cell.height)
        XCTAssertEqual(fill.x, cell.x, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(fill.y, cell.y)
        XCTAssertGreaterThanOrEqual(fill.y + fill.height, cell.y + cell.height - 1e-9)

        // Feet preset zooms in and shifts focus toward the bottom edge.
        let feet = ShareCardPhotoLayout.drawRect(imageWidth: 1080, imageHeight: 1920, cell: cell, crop: .feet)
        XCTAssertEqual(feet.width, fill.width * ShareCardPhotoCrop.feet.zoom, accuracy: 1e-9)
        XCTAssertEqual(feet.height, fill.height * ShareCardPhotoCrop.feet.zoom, accuracy: 1e-9)
        XCTAssertLessThan(feet.y, fill.y)
        XCTAssertLessThanOrEqual(feet.x, cell.x)
        XCTAssertGreaterThanOrEqual(feet.x + feet.width, cell.x + cell.width - 1e-9)
        XCTAssertLessThanOrEqual(feet.y, cell.y)
        XCTAssertGreaterThanOrEqual(feet.y + feet.height, cell.y + cell.height - 1e-9)

        // Non-finite init values normalize safely.
        let sanitized = ShareCardPhotoCrop(mode: .fill, zoom: .nan, focusX: .infinity, focusY: -.infinity)
        XCTAssertEqual(sanitized.zoom, 1.0)
        XCTAssertEqual(sanitized.focusX, 0.5)
        XCTAssertEqual(sanitized.focusY, 0.5)
    }

    func testCropPannedTracksOneToOneAndClampsToEdges() {
        let cell = ShareCardPhotoRect(x: 0, y: 0, width: 300, height: 150)
        let start = ShareCardPhotoCrop(mode: .fill, zoom: 2.0, focusX: 0.5, focusY: 0.5)
        let r0 = ShareCardPhotoLayout.drawRect(imageWidth: 1080, imageHeight: 1920, cell: cell, crop: start)
        let shifted = ShareCardPhotoLayout.panned(
            crop: start, deltaX: 40, deltaY: -30,
            imageWidth: 1080, imageHeight: 1920, cell: cell
        )
        let r1 = ShareCardPhotoLayout.drawRect(imageWidth: 1080, imageHeight: 1920, cell: cell, crop: shifted)
        XCTAssertEqual(r1.x - r0.x, 40, accuracy: 1e-6)
        XCTAssertEqual(r1.y - r0.y, -30, accuracy: 1e-6)

        // Extreme drag clamps strictly to the cell boundary.
        let clamped = ShareCardPhotoLayout.panned(
            crop: start, deltaX: 10_000, deltaY: -10_000,
            imageWidth: 1080, imageHeight: 1920, cell: cell
        )
        let rClamped = ShareCardPhotoLayout.drawRect(imageWidth: 1080, imageHeight: 1920, cell: cell, crop: clamped)
        XCTAssertEqual(rClamped.x, cell.x, accuracy: 1e-6)
        XCTAssertEqual(rClamped.y + rClamped.height, cell.y + cell.height, accuracy: 1e-6)

        // Panning from .fit promotes to .fill.
        let promoted = ShareCardPhotoLayout.panned(
            crop: .fit, deltaX: 0, deltaY: 0,
            imageWidth: 1080, imageHeight: 1920, cell: cell
        )
        XCTAssertEqual(promoted.mode, .fill)
    }

    func testCropAnchoredPinchKeepsFocalPointUnderFingers() {
        let cell = ShareCardPhotoRect(x: 0, y: 0, width: 400, height: 200)
        let start = ShareCardPhotoCrop(mode: .fill, zoom: 1.5, focusX: 0.5, focusY: 0.5)
        let r0 = ShareCardPhotoLayout.drawRect(imageWidth: 1000, imageHeight: 1000, cell: cell, crop: start)
        let sx = 180.0
        let sy = 120.0
        let cx = 210.0
        let cy = 95.0
        let u0 = (sx - r0.x) / r0.width
        let v0 = (sy - r0.y) / r0.height

        let next = ShareCardPhotoLayout.anchoredPinch(
            startCrop: start, scale: 2.0,
            startFocalX: sx, startFocalY: sy,
            currentFocalX: cx, currentFocalY: cy,
            imageWidth: 1000, imageHeight: 1000, cell: cell
        )
        XCTAssertEqual(next.mode, .fill)
        XCTAssertEqual(next.zoom, 3.0, accuracy: 1e-9)
        let r1 = ShareCardPhotoLayout.drawRect(imageWidth: 1000, imageHeight: 1000, cell: cell, crop: next)
        XCTAssertEqual((cx - r1.x) / r1.width, u0, accuracy: 1e-6)
        XCTAssertEqual((cy - r1.y) / r1.height, v0, accuracy: 1e-6)
    }
}
