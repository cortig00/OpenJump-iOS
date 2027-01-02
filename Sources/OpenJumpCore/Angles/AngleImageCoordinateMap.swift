import Foundation

/// Maps stored angle marker coordinates (in original source-image pixels) onto
/// a presentation rect. R1 decodes large stored PNGs downsampled (2048 px), so
/// drawing a downsampled image frees the marker space from the decoded pixel
/// size: markers stay in original `imageWidth`/`imageHeight` coordinates and
/// must be projected against the source size, never the decoded bitmap size.
public enum AngleImageCoordinateMap {
    /// Projection scale from decoded bitmap pixels back to source pixels.
    /// Returns nil for non-positive dimensions.
    public static func sourceScale(
        decodedWidth: Int,
        decodedHeight: Int,
        sourceWidth: Int,
        sourceHeight: Int
    ) -> (x: Double, y: Double)? {
        guard decodedWidth > 0, decodedHeight > 0,
              sourceWidth > 0, sourceHeight > 0 else { return nil }
        return (Double(sourceWidth) / Double(decodedWidth),
                Double(sourceHeight) / Double(decodedHeight))
    }

    /// Maps a source-space marker point into a drawn rect whose image covers
    /// `[originX, originX + drawnWidth] × [originY, originY + drawnHeight]`.
    public static func canvasPoint(
        _ point: AnglePoint,
        sourceWidth: Double,
        sourceHeight: Double,
        originX: Double,
        originY: Double,
        drawnWidth: Double,
        drawnHeight: Double
    ) -> (x: Double, y: Double) {
        guard sourceWidth > 0, sourceHeight > 0 else { return (originX, originY) }
        return (
            originX + point.x / sourceWidth * drawnWidth,
            originY + point.y / sourceHeight * drawnHeight
        )
    }
}
