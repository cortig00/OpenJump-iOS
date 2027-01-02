import Foundation

/// Normalized geometry for the optional takeoff/landing photo band on jump
/// share cards. Pure math so the renderer and tests agree that photos, hero
/// metric, secondary rows and footer never overlap.
public struct ShareCardPhotoRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Pure framing/zoom specification for share-card photos. In `.fit` mode the
/// full image is letterboxed inside the cell; in `.fill` mode it aspect-fills
/// the cell and scales around `(focusX, focusY)` (normalized `0...1`).
public struct ShareCardPhotoCrop: Equatable, Sendable {
    public enum Mode: String, Equatable, Sendable {
        case fit
        case fill
    }

    public static let minZoom: Double = 1.0
    public static let maxZoom: Double = 6.0

    public var mode: Mode
    public var zoom: Double
    public var focusX: Double
    public var focusY: Double

    public init(
        mode: Mode = .fit,
        zoom: Double = 1.0,
        focusX: Double = 0.5,
        focusY: Double = 0.5
    ) {
        self.mode = mode
        let safeZoom = zoom.isFinite ? zoom : 1.0
        self.zoom = min(Self.maxZoom, max(Self.minZoom, safeZoom))
        let safeX = focusX.isFinite ? focusX : 0.5
        let safeY = focusY.isFinite ? focusY : 0.5
        self.focusX = min(1.0, max(0.0, safeX))
        self.focusY = min(1.0, max(0.0, safeY))
    }

    public static let fit = ShareCardPhotoCrop(mode: .fit, zoom: 1.0, focusX: 0.5, focusY: 0.5)
    public static let fillCenter = ShareCardPhotoCrop(mode: .fill, zoom: 1.0, focusX: 0.5, focusY: 0.5)
    public static let feet = ShareCardPhotoCrop(mode: .fill, zoom: 2.2, focusX: 0.5, focusY: 0.85)

    public var isCropped: Bool { mode == .fill }
}

public enum ShareCardPhotoLayout {
    public static let maxPhotos = 2
    /// Photo band vertical position/height as fractions of card height.
    public static let bandTopFraction = 0.295
    public static let bandHeightFraction = 0.13
    /// Hero/unit/name are shifted down by this fraction when photos exist.
    public static let heroOffsetFraction = 0.105
    public static let baseHeroValueCenter = 0.42
    public static let baseHeroUnitCenter = 0.525
    public static let baseHeroNameCenter = 0.58
    /// Secondary rows start lower and use a tighter step with photos.
    public static let rowStartFractionWithPhotos = 0.775
    public static let rowStartFractionWithoutPhotos = 0.68
    public static let rowStepFractionWithPhotos = 0.045
    public static let rowStepFractionWithoutPhotos = 0.052
    public static let rowLimitFraction = 0.89
    public static let maxRowsWithPhotos = 3
    public static let maxRowsWithoutPhotos = 5

    /// Rounded photo cell rects (in points/pixels of the target card), capped
    /// at two photos. Two photos share two half-width slots across the content
    /// margins; a single photo uses one half-width slot centered horizontally
    /// (never stretched to full width). Renderers aspect-fit each image into
    /// its cell so portrait frames are letterboxed rather than cropped.
    public static func photoRects(
        count: Int,
        width: Double,
        height: Double,
        margin: Double,
        gap: Double
    ) -> [ShareCardPhotoRect] {
        let shown = min(max(count, 0), maxPhotos)
        guard shown > 0, width > 0, height > 0 else { return [] }
        let gapValue = max(gap, 0)
        let slotCount = Double(maxPhotos)
        let available = max(width - 2 * margin - gapValue * (slotCount - 1), 0)
        let cellWidth = available / slotCount
        let cellHeight = height * bandHeightFraction
        let top = height * bandTopFraction
        let startX = shown == 1
            ? (width - cellWidth) / 2.0
            : margin
        return (0..<shown).map { index in
            ShareCardPhotoRect(
                x: startX + Double(index) * (cellWidth + gapValue),
                y: top,
                width: cellWidth,
                height: cellHeight
            )
        }
    }

    /// Largest rect with the image's aspect ratio that fits inside `cell`,
    /// centered (aspect-fit / letterbox). Never upscales beyond the cell.
    public static func aspectFitRect(
        imageWidth: Double,
        imageHeight: Double,
        cell: ShareCardPhotoRect
    ) -> ShareCardPhotoRect {
        guard imageWidth > 0, imageHeight > 0, cell.width > 0, cell.height > 0 else {
            return cell
        }
        let scale = min(cell.width / imageWidth, cell.height / imageHeight)
        let drawWidth = imageWidth * scale
        let drawHeight = imageHeight * scale
        return ShareCardPhotoRect(
            x: cell.x + (cell.width - drawWidth) / 2.0,
            y: cell.y + (cell.height - drawHeight) / 2.0,
            width: drawWidth,
            height: drawHeight
        )
    }

    /// Computes the image draw rect inside `cell` for a `ShareCardPhotoCrop`.
    /// `.fit` returns the centered aspect-fit rect; `.fill` aspect-fills the
    /// cell at `crop.zoom` centered on `(focusX, focusY)` and clamped so no
    /// empty margin ever appears inside `cell`.
    public static func drawRect(
        imageWidth: Double,
        imageHeight: Double,
        cell: ShareCardPhotoRect,
        crop: ShareCardPhotoCrop
    ) -> ShareCardPhotoRect {
        guard imageWidth > 0, imageHeight > 0, cell.width > 0, cell.height > 0 else {
            return cell
        }
        if crop.mode == .fit {
            return aspectFitRect(imageWidth: imageWidth, imageHeight: imageHeight, cell: cell)
        }
        let z = min(ShareCardPhotoCrop.maxZoom, max(ShareCardPhotoCrop.minZoom, crop.zoom.isFinite ? crop.zoom : 1.0))
        let fx = min(1.0, max(0.0, crop.focusX.isFinite ? crop.focusX : 0.5))
        let fy = min(1.0, max(0.0, crop.focusY.isFinite ? crop.focusY : 0.5))
        let coverScale = max(cell.width / imageWidth, cell.height / imageHeight)
        let drawWidth = imageWidth * coverScale * z
        let drawHeight = imageHeight * coverScale * z
        let desiredX = cell.x + cell.width / 2.0 - fx * drawWidth
        let desiredY = cell.y + cell.height / 2.0 - fy * drawHeight
        let minX = cell.x + cell.width - drawWidth
        let minY = cell.y + cell.height - drawHeight
        let x = min(cell.x, max(minX, desiredX))
        let y = min(cell.y, max(minY, desiredY))
        return ShareCardPhotoRect(x: x, y: y, width: drawWidth, height: drawHeight)
    }

    /// Translates the crop by `(deltaX, deltaY)` in cell coordinates with 1:1
    /// finger tracking, promoting `.fit` to `.fill` and clamping to cell edges.
    public static func panned(
        crop: ShareCardPhotoCrop,
        deltaX: Double,
        deltaY: Double,
        imageWidth: Double,
        imageHeight: Double,
        cell: ShareCardPhotoRect
    ) -> ShareCardPhotoCrop {
        guard imageWidth.isFinite, imageHeight.isFinite,
              cell.width.isFinite, cell.height.isFinite,
              imageWidth > 0, imageHeight > 0, cell.width > 0, cell.height > 0 else {
            return crop
        }
        let base = crop.mode == .fill ? crop : .fillCenter
        let startRect = drawRect(imageWidth: imageWidth, imageHeight: imageHeight, cell: cell, crop: base)
        guard startRect.width > 0, startRect.height > 0 else { return base }
        let dx = deltaX.isFinite ? deltaX : 0
        let dy = deltaY.isFinite ? deltaY : 0
        let rawX = startRect.x + dx
        let rawY = startRect.y + dy
        let clampedX = min(cell.x, max(cell.x + cell.width - startRect.width, rawX))
        let clampedY = min(cell.y, max(cell.y + cell.height - startRect.height, rawY))
        let focusX = (cell.x + cell.width / 2.0 - clampedX) / startRect.width
        let focusY = (cell.y + cell.height / 2.0 - clampedY) / startRect.height
        return ShareCardPhotoCrop(mode: .fill, zoom: base.zoom, focusX: focusX, focusY: focusY)
    }

    /// Zooms and pans around the gesture's focal point in cell coordinates so
    /// the image point under `startFocal` stays locked under `currentFocal`.
    public static func anchoredPinch(
        startCrop: ShareCardPhotoCrop,
        scale: Double,
        startFocalX: Double,
        startFocalY: Double,
        currentFocalX: Double,
        currentFocalY: Double,
        imageWidth: Double,
        imageHeight: Double,
        cell: ShareCardPhotoRect
    ) -> ShareCardPhotoCrop {
        guard imageWidth.isFinite, imageHeight.isFinite,
              cell.width.isFinite, cell.height.isFinite,
              imageWidth > 0, imageHeight > 0, cell.width > 0, cell.height > 0 else {
            return startCrop
        }
        let base = startCrop.mode == .fill ? startCrop : .fillCenter
        let startRect = drawRect(imageWidth: imageWidth, imageHeight: imageHeight, cell: cell, crop: base)
        guard startRect.width > 0, startRect.height > 0 else { return base }
        let centerX = cell.x + cell.width / 2.0
        let centerY = cell.y + cell.height / 2.0
        let sx = startFocalX.isFinite ? startFocalX : centerX
        let sy = startFocalY.isFinite ? startFocalY : centerY
        let cx = currentFocalX.isFinite ? currentFocalX : centerX
        let cy = currentFocalY.isFinite ? currentFocalY : centerY
        let safeScale = (scale.isFinite && scale > 0) ? scale : 1.0
        let u = (sx - startRect.x) / startRect.width
        let v = (sy - startRect.y) / startRect.height
        let z1 = min(ShareCardPhotoCrop.maxZoom, max(ShareCardPhotoCrop.minZoom, base.zoom * safeScale))
        let coverScale = max(cell.width / imageWidth, cell.height / imageHeight)
        let newW = imageWidth * coverScale * z1
        let newH = imageHeight * coverScale * z1
        guard newW > 0, newH > 0 else { return base }
        let rawX = cx - u * newW
        let rawY = cy - v * newH
        let clampedX = min(cell.x, max(cell.x + cell.width - newW, rawX))
        let clampedY = min(cell.y, max(cell.y + cell.height - newH, rawY))
        let focusX = (centerX - clampedX) / newW
        let focusY = (centerY - clampedY) / newH
        return ShareCardPhotoCrop(mode: .fill, zoom: z1, focusX: focusX, focusY: focusY)
    }

    public enum RowKind: String, Equatable, Sendable {
        case secondary
        case estimate
    }

    /// Row order for the secondary area. With "include estimates" enabled,
    /// estimates are placed first so the toggle remains effective when the
    /// photo layout caps visible rows at three.
    public static func orderedRowKinds(
        secondaryCount: Int,
        estimateCount: Int,
        includeEstimates: Bool
    ) -> [RowKind] {
        let secondary = [RowKind](repeating: .secondary, count: max(secondaryCount, 0))
        guard includeEstimates else { return secondary }
        return [RowKind](repeating: .estimate, count: max(estimateCount, 0)) + secondary
    }

    public static func bandBottomY(height: Double) -> Double {
        height * (bandTopFraction + bandHeightFraction)
    }

    public static func heroCenterY(
        baseFraction: Double,
        height: Double,
        hasPhotos: Bool
    ) -> Double {
        height * (baseFraction + (hasPhotos ? heroOffsetFraction : 0))
    }

    public static func rowCenterY(index: Int, height: Double, hasPhotos: Bool) -> Double {
        let start = hasPhotos ? rowStartFractionWithPhotos : rowStartFractionWithoutPhotos
        let step = hasPhotos ? rowStepFractionWithPhotos : rowStepFractionWithoutPhotos
        return height * (start + Double(index) * step)
    }

    /// Row indices that fit before the footer: up to 3 with photos, 5 without;
    /// each center must stay below `rowLimitFraction`.
    public static func visibleRowIndices(hasPhotos: Bool, totalRows: Int) -> [Int] {
        guard totalRows > 0 else { return [] }
        let limit = hasPhotos ? maxRowsWithPhotos : maxRowsWithoutPhotos
        var result: [Int] = []
        for index in 0..<min(totalRows, limit) {
            let center = (hasPhotos ? rowStartFractionWithPhotos : rowStartFractionWithoutPhotos)
                + Double(index) * (hasPhotos ? rowStepFractionWithPhotos : rowStepFractionWithoutPhotos)
            if center < rowLimitFraction {
                result.append(index)
            }
        }
        return result
    }
}
