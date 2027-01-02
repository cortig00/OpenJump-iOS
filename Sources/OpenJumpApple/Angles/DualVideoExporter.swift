#if os(iOS)
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal
import OpenJumpCore
import UIKit

enum DualVideoLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case sideBySide
    case topBottom
    case overlay
    var id: String { rawValue }
}

enum DualVideoOverlayBlend: String, CaseIterable, Identifiable, Sendable {
    case opacity
    case wipeVertical
    case wipeHorizontal
    var id: String { rawValue }
}

struct DualVideoKeyframeSnapshot: Identifiable, @unchecked Sendable {
    let id = UUID()
    let imageA: CGImage?
    let imageB: CGImage?
    let labelA: String
    let labelB: String
    let frameLabelA: String?
    let frameLabelB: String?
    let timeLabel: String
    let angleSummary: String?
    let viewportA: DualVideoViewports.Viewport
    let viewportB: DualVideoViewports.Viewport
    let anglesA: [DualVideoQuickAngle]
    let anglesB: [DualVideoQuickAngle]

    init(
        imageA: CGImage?,
        imageB: CGImage?,
        labelA: String,
        labelB: String,
        frameLabelA: String?,
        frameLabelB: String?,
        timeLabel: String,
        angleSummary: String?,
        viewportA: DualVideoViewports.Viewport = .init(),
        viewportB: DualVideoViewports.Viewport = .init(),
        anglesA: [DualVideoQuickAngle] = [],
        anglesB: [DualVideoQuickAngle] = []
    ) {
        self.imageA = imageA
        self.imageB = imageB
        self.labelA = labelA
        self.labelB = labelB
        self.frameLabelA = frameLabelA
        self.frameLabelB = frameLabelB
        self.timeLabel = timeLabel
        self.angleSummary = angleSummary
        self.viewportA = viewportA
        self.viewportB = viewportB
        self.anglesA = anglesA
        self.anglesB = anglesB
    }
}

struct DualVideoRenderOptions: Sendable {
    let layout: DualVideoLayoutMode
    let overlayBlend: DualVideoOverlayBlend
    let opacity: Double
    let wipeFraction: Double
    let viewportA: DualVideoViewports.Viewport
    let viewportB: DualVideoViewports.Viewport
    let referenceOverlay: AngleReferenceOverlay?
    let anglesA: [DualVideoQuickAngle]
    let anglesB: [DualVideoQuickAngle]
    let labelA: String
    let labelB: String
    let showHud: Bool
    let phaseNormalized: Bool
    let angleSummary: String?
    let locale: Locale
}

/// Shared CoreGraphics compositor used for still snapshots, keyframe sequence
/// strips, and static overlay pre-rendering. Expects UIKit top-down coordinates.
enum DualVideoCompositor {
    fileprivate static func drawAnglesForPane(
        cgContext: CGContext,
        sourceSize: CGSize,
        in rect: CGRect,
        viewport: DualVideoViewports.Viewport,
        angles: [DualVideoQuickAngle],
        locale: Locale
    ) {
        guard !angles.isEmpty, sourceSize.width > 0, sourceSize.height > 0 else { return }
        let geometry = (try? VideoPresentationGeometry(width: Int(sourceSize.width), height: Int(sourceSize.height)))
            ?? (try! VideoPresentationGeometry(width: 1, height: 1))
        let transform = AngleViewportTransform(
            geometry: geometry,
            canvasWidth: Double(rect.width),
            canvasHeight: Double(rect.height),
            zoom: 1, panX: 0, panY: 0
        )
        let fitted = transform.displayedRect
        let baseRect = CGRect(
            x: rect.minX + fitted.x,
            y: rect.minY + fitted.y,
            width: fitted.width,
            height: fitted.height
        )
        let pan = viewport.offset(in: rect.size)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let srcW = Double(sourceSize.width)

        let adjustedAngles: [OpenJumpCore.Angle] = angles.enumerated().compactMap { idx, item in
            let mapped: DualVideoQuickAngle
            if viewport.mirrored {
                mapped = DualVideoQuickAngle(
                    id: item.id,
                    slot: item.slot,
                    frameIndex: item.frameIndex,
                    a: AnglePoint(x: srcW - item.a.x, y: item.a.y),
                    b: AnglePoint(x: srcW - item.b.x, y: item.b.y),
                    c: AnglePoint(x: srcW - item.c.x, y: item.c.y),
                    colorArgb: item.colorArgb,
                    label: item.label
                )
            } else {
                mapped = item
            }
            return mapped.toCoreAngle(localID: Int64(idx + 1))
        }
        guard !adjustedAngles.isEmpty else { return }

        cgContext.saveGState()
        cgContext.translateBy(x: center.x + pan.width, y: center.y + pan.height)
        cgContext.scaleBy(x: viewport.zoom, y: viewport.zoom)
        cgContext.translateBy(x: -center.x, y: -center.y)
        AngleReferenceOverlayDrawing.drawAngles(
            cgContext: cgContext,
            angles: adjustedAngles,
            sourceSize: sourceSize,
            targetRect: baseRect,
            formula: .direct,
            darkPill: true,
            locale: locale,
            viewportRect: rect
        )
        cgContext.restoreGState()
    }

    static func drawPane(
        cgContext: CGContext,
        image: CGImage?,
        in rect: CGRect,
        viewport: DualVideoViewports.Viewport,
        angles: [DualVideoQuickAngle],
        referenceOverlay: AngleReferenceOverlay?,
        locale: Locale,
        fillBackground: Bool = true,
        imageAlpha: CGFloat = 1.0
    ) {
        cgContext.saveGState()
        cgContext.clip(to: rect)
        if fillBackground {
            cgContext.setFillColor(UIColor(white: 0.06, alpha: 1).cgColor)
            cgContext.fill(rect)
        }

        if let image, image.width > 0, image.height > 0 {
            let geometry = (try? VideoPresentationGeometry(width: image.width, height: image.height))
                ?? (try! VideoPresentationGeometry(width: 1, height: 1))
            let transform = AngleViewportTransform(
                geometry: geometry,
                canvasWidth: Double(rect.width),
                canvasHeight: Double(rect.height),
                zoom: 1, panX: 0, panY: 0
            )
            let fitted = transform.displayedRect
            let baseRect = CGRect(
                x: rect.minX + fitted.x,
                y: rect.minY + fitted.y,
                width: fitted.width,
                height: fitted.height
            )
            let pan = viewport.offset(in: rect.size)
            let center = CGPoint(x: rect.midX, y: rect.midY)

            // Draw the video bitmap with mirror flip applied ONLY to the image
            // so subsequent angle degree pills never render backwards.
            cgContext.saveGState()
            cgContext.translateBy(x: center.x + pan.width, y: center.y + pan.height)
            cgContext.scaleBy(x: viewport.zoom, y: viewport.zoom)
            if viewport.mirrored {
                cgContext.scaleBy(x: -1, y: 1)
            }
            cgContext.translateBy(x: -center.x, y: -center.y)

            UIGraphicsPushContext(cgContext)
            UIImage(cgImage: image).draw(in: baseRect, blendMode: .normal, alpha: imageAlpha)
            UIGraphicsPopContext()
            cgContext.restoreGState()

            drawAnglesForPane(
                cgContext: cgContext,
                sourceSize: CGSize(width: image.width, height: image.height),
                in: rect,
                viewport: viewport,
                angles: angles,
                locale: locale
            )
        }

        if let referenceOverlay, referenceOverlay.isActive {
            AngleReferenceOverlayDrawing.draw(cgContext: cgContext, rect: rect, overlay: referenceOverlay)
        }
        cgContext.restoreGState()
    }

    static func drawComposite(
        cgContext: CGContext,
        size: CGSize,
        imageA: CGImage?,
        imageB: CGImage?,
        options: DualVideoRenderOptions,
        relativeTimeUs: Int64?,
        phaseProgress: Double?,
        offsetUs: Int64?
    ) {
        let bounds = CGRect(origin: .zero, size: size)
        cgContext.setFillColor(UIColor.black.cgColor)
        cgContext.fill(bounds)

        let hudHeight: CGFloat = options.showHud ? max(30, round(size.height * 0.065)) : 0
        let mediaRect = CGRect(x: 0, y: 0, width: size.width, height: max(1, size.height - hudHeight))
        let spacing: CGFloat = 2

        switch options.layout {
        case .sideBySide:
            let halfW = (mediaRect.width - spacing) / 2
            let left = CGRect(x: 0, y: 0, width: halfW, height: mediaRect.height)
            let right = CGRect(x: halfW + spacing, y: 0, width: halfW, height: mediaRect.height)
            drawPane(
                cgContext: cgContext, image: imageA, in: left,
                viewport: options.viewportA, angles: options.anglesA,
                referenceOverlay: options.referenceOverlay, locale: options.locale
            )
            drawPane(
                cgContext: cgContext, image: imageB, in: right,
                viewport: options.viewportB, angles: options.anglesB,
                referenceOverlay: options.referenceOverlay, locale: options.locale
            )

        case .topBottom:
            let halfH = (mediaRect.height - spacing) / 2
            let top = CGRect(x: 0, y: 0, width: mediaRect.width, height: halfH)
            let bottom = CGRect(x: 0, y: halfH + spacing, width: mediaRect.width, height: halfH)
            drawPane(
                cgContext: cgContext, image: imageA, in: top,
                viewport: options.viewportA, angles: options.anglesA,
                referenceOverlay: options.referenceOverlay, locale: options.locale
            )
            drawPane(
                cgContext: cgContext, image: imageB, in: bottom,
                viewport: options.viewportB, angles: options.anglesB,
                referenceOverlay: options.referenceOverlay, locale: options.locale
            )

        case .overlay:
            drawPane(
                cgContext: cgContext, image: imageA, in: mediaRect,
                viewport: options.viewportA, angles: options.anglesA,
                referenceOverlay: nil, locale: options.locale
            )
            if let imageB {
                cgContext.saveGState()
                let frac = CGFloat(min(1, max(0, options.wipeFraction)))
                let isOpacity = options.overlayBlend == .opacity
                let alphaB: CGFloat = (isOpacity && imageA != nil)
                    ? CGFloat(min(1, max(0, options.opacity)))
                    : 1.0
                switch options.overlayBlend {
                case .opacity:
                    break
                case .wipeVertical:
                    let splitX = mediaRect.width * frac
                    cgContext.clip(to: CGRect(x: 0, y: 0, width: splitX, height: mediaRect.height))
                case .wipeHorizontal:
                    let splitY = mediaRect.height * frac
                    cgContext.clip(to: CGRect(x: 0, y: 0, width: mediaRect.width, height: splitY))
                }
                drawPane(
                    cgContext: cgContext, image: imageB, in: mediaRect,
                    viewport: options.viewportB, angles: options.anglesB,
                    referenceOverlay: nil, locale: options.locale,
                    fillBackground: !isOpacity || imageA == nil,
                    imageAlpha: alphaB
                )
                cgContext.restoreGState()

                if options.overlayBlend == .wipeVertical {
                    let splitX = mediaRect.width * frac
                    cgContext.setFillColor(UIColor.white.cgColor)
                    cgContext.fill(CGRect(x: splitX - 1, y: 0, width: 2, height: mediaRect.height))
                } else if options.overlayBlend == .wipeHorizontal {
                    let splitY = mediaRect.height * frac
                    cgContext.setFillColor(UIColor.white.cgColor)
                    cgContext.fill(CGRect(x: 0, y: splitY - 1, width: mediaRect.width, height: 2))
                }
            }
            if let overlay = options.referenceOverlay, overlay.isActive {
                AngleReferenceOverlayDrawing.draw(cgContext: cgContext, rect: mediaRect, overlay: overlay)
            }
        }

        if options.showHud {
            drawHudBar(
                cgContext: cgContext,
                rect: CGRect(x: 0, y: mediaRect.maxY, width: size.width, height: hudHeight),
                options: options,
                relativeTimeUs: relativeTimeUs,
                phaseProgress: phaseProgress,
                offsetUs: offsetUs
            )
        }
    }

    fileprivate static func drawHudBackgroundAndLabels(
        cgContext: CGContext,
        rect: CGRect,
        labelA: String,
        labelB: String
    ) {
        cgContext.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor)
        cgContext.fill(rect)
        cgContext.setFillColor(UIColor(white: 1, alpha: 0.14).cgColor)
        cgContext.fill(CGRect(x: 0, y: rect.minY, width: rect.width, height: 1))

        let fontSize = max(10, min(18, rect.height * 0.42))
        let pad = max(8, rect.height * 0.35)
        let mint = UIColor(red: 0.18, green: 0.83, blue: 0.75, alpha: 1)
        let cyan = UIColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1)

        var parts: [NSAttributedString] = []
        if !labelA.isEmpty {
            parts.append(NSAttributedString(
                string: labelA,
                attributes: [.font: UIFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: mint]
            ))
        }
        if !labelB.isEmpty {
            parts.append(NSAttributedString(
                string: labelB,
                attributes: [.font: UIFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: cyan]
            ))
        }

        let leftAttr = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            if i > 0 {
                leftAttr.append(NSAttributedString(
                    string: "  |  ",
                    attributes: [.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: UIColor(white: 1, alpha: 0.4)]
                ))
            }
            leftAttr.append(part)
        }

        UIGraphicsPushContext(cgContext)
        let leftSize = leftAttr.size()
        let availableLeft = max(40, rect.width * 0.52 - pad)
        leftAttr.draw(in: CGRect(
            x: pad,
            y: rect.midY - leftSize.height / 2,
            width: min(leftSize.width, availableLeft),
            height: leftSize.height
        ))
        UIGraphicsPopContext()
    }

    private static func drawHudBar(
        cgContext: CGContext,
        rect: CGRect,
        options: DualVideoRenderOptions,
        relativeTimeUs: Int64?,
        phaseProgress: Double?,
        offsetUs: Int64?
    ) {
        drawHudBackgroundAndLabels(
            cgContext: cgContext, rect: rect, labelA: options.labelA, labelB: options.labelB
        )
        let fontSize = max(10, min(18, rect.height * 0.42))
        let pad = max(8, rect.height * 0.35)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: UIColor.white,
        ]
        var rightComponents: [String] = []
        if let relativeTimeUs {
            rightComponents.append(AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: relativeTimeUs, locale: options.locale))
        }
        if options.phaseNormalized, let p = phaseProgress {
            rightComponents.append("\(Int((p * 100).rounded()))%")
        }
        if let offsetUs, offsetUs != 0 {
            rightComponents.append("B−A " + AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: offsetUs, locale: options.locale))
        }
        if let angleSummary = options.angleSummary, !angleSummary.isEmpty {
            rightComponents.append(angleSummary)
        }
        let rightAttr = NSAttributedString(string: rightComponents.joined(separator: " · "), attributes: attrs)
        UIGraphicsPushContext(cgContext)
        let rightSize = rightAttr.size()
        rightAttr.draw(at: CGPoint(x: rect.maxX - pad - rightSize.width, y: rect.midY - rightSize.height / 2))
        UIGraphicsPopContext()
    }

    static func renderStillImage(
        size: CGSize,
        imageA: CGImage?,
        imageB: CGImage?,
        options: DualVideoRenderOptions,
        relativeTimeUs: Int64?,
        phaseProgress: Double?,
        offsetUs: Int64?
    ) -> UIImage {
        let safeW = max(2, size.width.isFinite ? size.width : 720)
        let safeH = max(2, size.height.isFinite ? size.height : 720)
        let target = DualVideoExportSizing.outputDimensions(for: CGSize(width: safeW, height: safeH), maxSide: 1920)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { ctx in
            drawComposite(
                cgContext: ctx.cgContext,
                size: target,
                imageA: imageA,
                imageB: imageB,
                options: options,
                relativeTimeUs: relativeTimeUs,
                phaseProgress: phaseProgress,
                offsetUs: offsetUs
            )
        }
    }

    static func renderKeyframeStrip(
        snapshots: [DualVideoKeyframeSnapshot],
        title: String,
        locale: Locale = .current
    ) -> UIImage {
        let count = max(1, min(4, snapshots.count))
        let cols = Array(snapshots.prefix(count))
        let hasAnyA = cols.contains { $0.imageA != nil }
        let hasAnyB = cols.contains { $0.imageB != nil }
        let rows = (hasAnyA && hasAnyB) ? 2 : 1

        let colW: CGFloat = 420
        let cellH: CGFloat = 320
        let headerH: CGFloat = 56
        let colHeaderH: CGFloat = 38
        let gap: CGFloat = 4
        let totalW = CGFloat(count) * colW + CGFloat(count + 1) * gap
        let totalH = headerH + colHeaderH + CGFloat(rows) * cellH + CGFloat(rows + 2) * gap

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: totalW, height: totalH), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

            let titleAttr = NSAttributedString(
                string: title,
                attributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold), .foregroundColor: UIColor.white]
            )
            titleAttr.draw(at: CGPoint(x: 16, y: (headerH - titleAttr.size().height) / 2))

            let mint = UIColor(red: 0.18, green: 0.83, blue: 0.75, alpha: 1)
            let cyan = UIColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1)

            for (idx, snap) in cols.enumerated() {
                let x = gap + CGFloat(idx) * (colW + gap)
                let headerRect = CGRect(x: x, y: headerH, width: colW, height: colHeaderH)
                cg.setFillColor(UIColor(white: 0.12, alpha: 1).cgColor)
                cg.fill(headerRect)
                let tAttr = NSAttributedString(
                    string: snap.timeLabel + (snap.angleSummary.map { " · \($0)" } ?? ""),
                    attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .bold), .foregroundColor: UIColor.white]
                )
                tAttr.draw(at: CGPoint(
                    x: headerRect.midX - tAttr.size().width / 2,
                    y: headerRect.midY - tAttr.size().height / 2
                ))

                var rowY = headerH + colHeaderH + gap
                if hasAnyA {
                    let cell = CGRect(x: x, y: rowY, width: colW, height: cellH)
                    drawPane(
                        cgContext: cg, image: snap.imageA, in: cell,
                        viewport: snap.viewportA, angles: snap.anglesA,
                        referenceOverlay: nil, locale: locale
                    )
                    drawCornerTag(text: snap.frameLabelA ?? snap.labelA, color: mint, in: cell)
                    rowY += cellH + gap
                }
                if hasAnyB {
                    let cell = CGRect(x: x, y: rowY, width: colW, height: cellH)
                    drawPane(
                        cgContext: cg, image: snap.imageB, in: cell,
                        viewport: snap.viewportB, angles: snap.anglesB,
                        referenceOverlay: nil, locale: locale
                    )
                    drawCornerTag(text: snap.frameLabelB ?? snap.labelB, color: cyan, in: cell)
                }
            }
        }
    }

    /// Extracts up to 4 evenly spaced moments across `navigation.playbackRange`
    /// using `AVAssetImageGenerator`, preserving viewports and labels.
    static func extractAutoSnapshots(
        urlA: URL?,
        timesA: [Int64],
        urlB: URL?,
        timesB: [Int64],
        navigation: DualVideoNavigation,
        options: DualVideoRenderOptions,
        maxMoments: Int = 4
    ) async -> [DualVideoKeyframeSnapshot] {
        var cursor = navigation
        if cursor.mode != .locked { cursor.select(.locked) }
        let range = cursor.playbackRange
        let count = min(maxMoments, max(1, range.count))
        let masterIndices: [Int]
        if count == 1 {
            masterIndices = [range.lowerBound]
        } else {
            masterIndices = (0..<count).map { i in
                let fraction = Double(i) / Double(count - 1)
                return range.lowerBound + Int((fraction * Double(range.upperBound - range.lowerBound)).rounded())
            }
        }

        let genA = urlA.map { makeGenerator(url: $0) }
        let genB = urlB.map { makeGenerator(url: $0) }

        var results: [DualVideoKeyframeSnapshot] = []
        for idx in masterIndices {
            if Task.isCancelled { break }
            cursor.seek(idx)
            let imgA: CGImage?
            if let genA, timesA.indices.contains(cursor.indexA) {
                imgA = await generateFrame(genA, ptsUs: timesA[cursor.indexA])
            } else {
                imgA = nil
            }
            let imgB: CGImage?
            if let genB, timesB.indices.contains(cursor.indexB) {
                imgB = await generateFrame(genB, ptsUs: timesB[cursor.indexB])
            } else {
                imgB = nil
            }
            let timeLabel: String
            if cursor.isPhaseNormalizedActive, let p = cursor.phaseProgress {
                timeLabel = "\(Int((p * 100).rounded()))%"
            } else {
                timeLabel = AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: cursor.relativeTimeUs, locale: options.locale)
            }
            results.append(DualVideoKeyframeSnapshot(
                imageA: imgA,
                imageB: imgB,
                labelA: options.labelA,
                labelB: options.labelB,
                frameLabelA: imgA != nil ? "A #\(cursor.indexA + 1)" : nil,
                frameLabelB: imgB != nil ? "B #\(cursor.indexB + 1)" : nil,
                timeLabel: timeLabel,
                angleSummary: nil,
                viewportA: options.viewportA,
                viewportB: options.viewportB,
                anglesA: [],
                anglesB: []
            ))
        }
        return results
    }

    private static func makeGenerator(url: URL) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        let tol = CMTime(seconds: 0.05, preferredTimescale: 1_000_000)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        return gen
    }

    private static func generateFrame(_ generator: AVAssetImageGenerator, ptsUs: Int64) async -> CGImage? {
        let time = CMTime(value: ptsUs, timescale: 1_000_000)
        return await Task.detached(priority: .userInitiated) {
            try? generator.copyCGImage(at: time, actualTime: nil)
        }.value
    }

    private static func drawCornerTag(text: String, color: UIColor, in rect: CGRect) {
        let attr = NSAttributedString(
            string: text,
            attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: color]
        )
        let size = attr.size()
        let bg = CGRect(x: rect.minX + 8, y: rect.minY + 8, width: size.width + 12, height: size.height + 6)
        let path = UIBezierPath(roundedRect: bg, cornerRadius: 6)
        UIColor.black.withAlphaComponent(0.72).setFill()
        path.fill()
        attr.draw(at: CGPoint(x: bg.minX + 6, y: bg.minY + 3))
    }
}

/// Fast GPU-first offline dual-video MP4 exporter matching `VideoExportEngine`:
/// - Native NV12 VideoToolbox decoding (`CVPixelBuffer`, zero `createCGImage`)
/// - Metal `CIContext` with `.cacheIntermediates: false`
/// - Static overlay (angles, guides, wipe line, HUD bar & labels) pre-rendered ONCE
/// - Strict per-frame `autoreleasepool` so RSS stays low on 3 GB RAM devices (iPhone XR)
actor DualVideoExporter {
    enum ExportError: Error {
        case unreadableVideo
        case noFramesScheduled
        case durationTooLong
        case writerFailed(String)
    }

    private final class SequentialPixelReader {
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private let orientation: CGImagePropertyOrientation
        private let timesUs: [Int64]
        let presentationSize: CGSize
        private var currentIndex: Int = -1
        private var currentBuffer: CVPixelBuffer?
        private var finished = false

        init(url: URL, timesUs: [Int64], startIndex: Int, endIndex: Int) async throws {
            self.timesUs = timesUs
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw ExportError.unreadableVideo
            }
            let naturalSize = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let rotation = EncoderVideoTracker.rotationDegrees(transform: transform)
            switch rotation {
            case 90:
                orientation = .right
                presentationSize = CGSize(width: abs(naturalSize.height), height: abs(naturalSize.width))
            case 180:
                orientation = .down
                presentationSize = CGSize(width: abs(naturalSize.width), height: abs(naturalSize.height))
            case 270:
                orientation = .left
                presentationSize = CGSize(width: abs(naturalSize.height), height: abs(naturalSize.width))
            default:
                orientation = .up
                presentationSize = CGSize(width: abs(naturalSize.width), height: abs(naturalSize.height))
            }

            reader = try AVAssetReader(asset: asset)
            let rawMinPts = timesUs.indices.contains(startIndex) ? timesUs[startIndex] : 0
            let rawMaxPts = timesUs.indices.contains(endIndex) ? timesUs[endIndex] : (timesUs.last ?? 0)
            if rawMinPts > 150_000, rawMaxPts >= rawMinPts {
                let minPts = rawMinPts - 80_000
                let durationPts = max(150_000, rawMaxPts - minPts + 80_000)
                reader.timeRange = CMTimeRange(
                    start: CMTime(value: minPts, timescale: 1_000_000),
                    duration: CMTime(value: durationPts, timescale: 1_000_000)
                )
            }

            output = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                ]
            )
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw ExportError.unreadableVideo }
            reader.add(output)
            guard reader.startReading() else { throw ExportError.unreadableVideo }
        }

        func orientedImage(for targetIndex: Int) -> CIImage? {
            if timesUs.indices.contains(targetIndex), targetIndex != currentIndex, !finished {
                let targetPts = timesUs[targetIndex]
                while !finished {
                    var shouldStop = false
                    autoreleasepool {
                        guard let sample = output.copyNextSampleBuffer() else {
                            finished = true
                            shouldStop = true
                            return
                        }
                        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
                        let cmPts = CMSampleBufferGetPresentationTimeStamp(sample)
                        let ptsUs = Int64((CMTimeGetSeconds(cmPts) * 1_000_000).rounded())
                        if ptsUs >= targetPts - 1_500 || currentBuffer == nil {
                            currentBuffer = buffer
                            currentIndex = targetIndex
                            if ptsUs >= targetPts - 1_500 {
                                shouldStop = true
                            }
                        }
                    }
                    if shouldStop { break }
                }
            }
            guard let buffer = currentBuffer else { return nil }
            let oriented = CIImage(cvPixelBuffer: buffer).oriented(orientation)
            let origin = oriented.extent.origin
            if origin != .zero {
                return oriented.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
            }
            return oriented
        }

        func cancel() {
            currentBuffer = nil
            if reader.status == .reading { reader.cancelReading() }
        }
    }

    func export(
        urlA: URL?,
        timesA: [Int64],
        urlB: URL?,
        timesB: [Int64],
        navigation: DualVideoNavigation,
        playbackRate: Double,
        canvasSize: CGSize,
        options: DualVideoRenderOptions,
        availableCapacityBytes: Int64?,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let plan = DualVideoExportSchedule.build(
            navigation: navigation, timesA: timesA, timesB: timesB, playbackRate: playbackRate, maxOutputFps: 60.0
        )
        guard !plan.frames.isEmpty else { throw ExportError.noFramesScheduled }
        guard plan.totalOutputDurationUs <= VideoExportValidator.maxDurationUs else {
            throw ExportError.durationTooLong
        }

        let targetSize = DualVideoExportSizing.outputDimensions(for: canvasSize, maxSide: 1280)
        let targetW = Int(targetSize.width)
        let targetH = Int(targetSize.height)

        var lastError: Error?
        for codec in VideoExportCodecPolicy.candidates(hevcSupported: nil) {
            try Task.checkCancellation()
            do {
                return try await exportWithCodec(
                    codec: codec,
                    targetW: targetW,
                    targetH: targetH,
                    urlA: urlA,
                    timesA: timesA,
                    urlB: urlB,
                    timesB: timesB,
                    plan: plan,
                    options: options,
                    offsetUs: navigation.offsetUs,
                    availableCapacityBytes: availableCapacityBytes,
                    progress: progress
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as StorageSpaceError {
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError ?? ExportError.writerFailed("no supported codec")
    }

    private func exportWithCodec(
        codec: VideoExportCodec,
        targetW: Int,
        targetH: Int,
        urlA: URL?,
        timesA: [Int64],
        urlB: URL?,
        timesB: [Int64],
        plan: DualVideoExportSchedule.Plan,
        options: DualVideoRenderOptions,
        offsetUs: Int64,
        availableCapacityBytes: Int64?,
        progress: @Sendable (Double) -> Void
    ) async throws -> URL {
        let profile = VideoExportProfile.make(
            presentationWidth: targetW, presentationHeight: targetH, fps: plan.effectiveFps
        )
        let bitrate = VideoExportCodecPolicy.targetBitrate(
            baseBitrateBps: profile.targetVideoBitrate, codec: codec
        )
        let projectedBytes = Int64(
            (Double(bitrate) / 8.0 * Double(plan.totalOutputDurationUs) / 1_000_000.0).rounded(.up)
        )
        try StorageSpacePreflight.requireSpace(requiredBytes: projectedBytes, availableBytes: availableCapacityBytes)

        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-export-dual-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: outDir) } }
        let outURL = outDir.appendingPathComponent("openjump_comparison.mp4")

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: plan.effectiveFps,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: targetW,
            AVVideoHeightKey: targetH,
            AVVideoCompressionPropertiesKey: compression,
        ]

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = 1_000_000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: targetW,
                kCVPixelBufferHeightKey as String: targetH,
            ]
        )
        guard writer.canApply(outputSettings: settings, forMediaType: .video),
              writer.canAdd(input) else {
            throw ExportError.writerFailed("rejected settings")
        }
        writer.add(input)

        let ciContext: CIContext
        if let device = MTLCreateSystemDefaultDevice() {
            ciContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false, .priorityRequestLow: false])
        } else {
            ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
        }

        let indicesA = plan.frames.compactMap(\.indexA)
        let indicesB = plan.frames.compactMap(\.indexB)
        let readerA: SequentialPixelReader? = if let urlA, !timesA.isEmpty, let minA = indicesA.min(), let maxA = indicesA.max() {
            try await SequentialPixelReader(url: urlA, timesUs: timesA, startIndex: minA, endIndex: maxA)
        } else { nil }
        let readerB: SequentialPixelReader? = if let urlB, !timesB.isEmpty, let minB = indicesB.min(), let maxB = indicesB.max() {
            try await SequentialPixelReader(url: urlB, timesUs: timesB, startIndex: minB, endIndex: maxB)
        } else { nil }
        defer {
            readerA?.cancel()
            readerB?.cancel()
        }

        guard writer.startWriting() else {
            throw ExportError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        let canvasSize = CGSize(width: targetW, height: targetH)
        let canvasH = CGFloat(targetH)
        let targetBounds = CGRect(origin: .zero, size: canvasSize)
        let hudHeight: CGFloat = options.showHud ? max(30, round(canvasH * 0.065)) : 0
        let mediaRectUI = CGRect(x: 0, y: 0, width: CGFloat(targetW), height: max(1, canvasH - hudHeight))
        let spacing: CGFloat = 2

        let paneAUI: CGRect
        let paneBUI: CGRect
        switch options.layout {
        case .sideBySide:
            let halfW = (mediaRectUI.width - spacing) / 2
            paneAUI = CGRect(x: 0, y: 0, width: halfW, height: mediaRectUI.height)
            paneBUI = CGRect(x: halfW + spacing, y: 0, width: halfW, height: mediaRectUI.height)
        case .topBottom:
            let halfH = (mediaRectUI.height - spacing) / 2
            paneAUI = CGRect(x: 0, y: 0, width: mediaRectUI.width, height: halfH)
            paneBUI = CGRect(x: 0, y: halfH + spacing, width: mediaRectUI.width, height: halfH)
        case .overlay:
            paneAUI = mediaRectUI
            paneBUI = mediaRectUI
        }

        let paneACI = DualVideoExportSizing.ciRect(fromUIRect: paneAUI, canvasHeight: canvasH)
        let paneBCI = DualVideoExportSizing.ciRect(fromUIRect: paneBUI, canvasHeight: canvasH)
        let frac = CGFloat(min(1, max(0, options.wipeFraction)))
        let clipBUI: CGRect
        if options.layout == .overlay && options.overlayBlend == .wipeVertical {
            clipBUI = CGRect(x: 0, y: 0, width: mediaRectUI.width * frac, height: mediaRectUI.height)
        } else if options.layout == .overlay && options.overlayBlend == .wipeHorizontal {
            clipBUI = CGRect(x: 0, y: 0, width: mediaRectUI.width, height: mediaRectUI.height * frac)
        } else {
            clipBUI = paneBUI
        }
        let clipBCI = DualVideoExportSizing.ciRect(fromUIRect: clipBUI, canvasHeight: canvasH)

        // Pre-render static overlays ONCE (angles, plumb/grid, wipe divider, HUD bar + labels).
        let needsStaticOverlay = options.showHud
            || options.referenceOverlay?.isActive == true
            || !options.anglesA.isEmpty
            || !options.anglesB.isEmpty
            || (options.layout == .overlay && options.overlayBlend != .opacity)
        let staticOverlayCI: CIImage? = needsStaticOverlay ? Self.makeStaticOverlayCI(
            size: canvasSize,
            mediaRectUI: mediaRectUI,
            paneAUI: paneAUI,
            paneBUI: paneBUI,
            sourceSizeA: readerA?.presentationSize ?? .zero,
            sourceSizeB: readerB?.presentationSize ?? .zero,
            hudRectUI: CGRect(x: 0, y: mediaRectUI.maxY, width: canvasSize.width, height: hudHeight),
            options: options
        ) : nil

        let blackBG = CIImage(color: CIColor.black).cropped(to: targetBounds)
        let paneTintColor = CIColor(red: 0.06, green: 0.06, blue: 0.06, alpha: 1)
        let paneABG = CIImage(color: paneTintColor).cropped(to: paneACI)
        let paneBBG = options.layout == .overlay ? nil : CIImage(color: paneTintColor).cropped(to: paneBCI)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let hudRectUI = CGRect(x: 0, y: mediaRectUI.maxY, width: canvasSize.width, height: hudHeight)
        let hudFontSize = max(10, min(18, hudHeight * 0.42))
        let hudPad = max(8, hudHeight * 0.35)
        let hudTextAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: hudFontSize, weight: .bold),
            .foregroundColor: UIColor.white,
        ]
        let offsetSuffix: String = offsetUs != 0
            ? "B−A " + AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: offsetUs, locale: options.locale)
            : ""
        let alphaFilter = (options.layout == .overlay && options.overlayBlend == .opacity && readerA != nil)
            ? CIFilter(name: "CIColorMatrix")
            : nil
        let opacityValue = CGFloat(min(1, max(0, options.opacity)))

        func waitUntilReady() async throws {
            var yielded = false
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else {
                    throw ExportError.writerFailed(writer.error?.localizedDescription ?? "writer failed")
                }
                if !yielded {
                    yielded = true
                    await Task.yield()
                } else {
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            }
        }

        func transformPane(
            _ image: CIImage,
            paneUI: CGRect,
            paneCI: CGRect,
            clipCI: CGRect,
            viewport: DualVideoViewports.Viewport
        ) -> CIImage {
            let ext = image.extent
            guard ext.width > 0, ext.height > 0 else { return image }
            let geometry = (try? VideoPresentationGeometry(width: Int(ext.width.rounded()), height: Int(ext.height.rounded())))
                ?? (try! VideoPresentationGeometry(width: 1, height: 1))
            let fit = AngleViewportTransform(
                geometry: geometry,
                canvasWidth: Double(paneUI.width),
                canvasHeight: Double(paneUI.height),
                zoom: 1, panX: 0, panY: 0
            ).displayedRect
            let baseUI = CGRect(
                x: paneUI.minX + fit.x, y: paneUI.minY + fit.y, width: fit.width, height: fit.height
            )
            let baseCI = DualVideoExportSizing.ciRect(fromUIRect: baseUI, canvasHeight: canvasH)
            let sx = baseCI.width / ext.width
            let sy = baseCI.height / ext.height
            let pan = viewport.offset(in: paneUI.size)
            let centerCI = CGPoint(x: paneCI.midX, y: paneCI.midY)

            var transform = CGAffineTransform.identity
            transform = transform.translatedBy(x: centerCI.x + pan.width, y: centerCI.y - pan.height)
            transform = transform.scaledBy(x: viewport.mirrored ? -viewport.zoom : viewport.zoom, y: viewport.zoom)
            transform = transform.translatedBy(x: -centerCI.x, y: -centerCI.y)
            transform = transform.translatedBy(x: baseCI.minX, y: baseCI.minY)
            transform = transform.scaledBy(x: sx, y: sy)
            return image.transformed(by: transform).cropped(to: clipCI)
        }

        func renderNextFrame(slot: DualVideoExportFrame) -> CVPixelBuffer? {
            autoreleasepool {
                guard let pool = adaptor.pixelBufferPool else { return nil }
                var pixelBuffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
                      let buffer = pixelBuffer else { return nil }

                var composite = paneABG.composited(over: blackBG)
                if let paneBBG {
                    composite = paneBBG.composited(over: composite)
                }

                if let idxA = slot.indexA, let imgA = readerA?.orientedImage(for: idxA) {
                    let layerA = transformPane(imgA, paneUI: paneAUI, paneCI: paneACI, clipCI: paneACI, viewport: options.viewportA)
                    composite = layerA.composited(over: composite)
                }

                if let idxB = slot.indexB, let imgB = readerB?.orientedImage(for: idxB) {
                    var layerB = transformPane(imgB, paneUI: paneBUI, paneCI: paneBCI, clipCI: clipBCI, viewport: options.viewportB)
                    if let alphaFilter {
                        alphaFilter.setValue(layerB, forKey: kCIInputImageKey)
                        alphaFilter.setValue(CIVector(x: 0, y: 0, z: 0, w: opacityValue), forKey: "inputAVector")
                        if let faded = alphaFilter.outputImage {
                            layerB = faded.cropped(to: clipBCI)
                        }
                    }
                    composite = layerB.composited(over: composite)
                }

                if let staticOverlayCI {
                    composite = staticOverlayCI.composited(over: composite)
                }

                ciContext.render(composite, to: buffer, bounds: targetBounds, colorSpace: colorSpace)

                if options.showHud {
                    CVPixelBufferLockBaseAddress(buffer, [])
                    if let cg = CGContext(
                        data: CVPixelBufferGetBaseAddress(buffer),
                        width: targetW,
                        height: targetH,
                        bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                    ) {
                        cg.saveGState()
                        cg.translateBy(x: 0, y: canvasH)
                        cg.scaleBy(x: 1, y: -1)
                        var parts: [String] = [
                            AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: slot.relativeTimeUs, locale: options.locale)
                        ]
                        if options.phaseNormalized, let p = slot.phaseProgress {
                            parts.append("\(Int((p * 100).rounded()))%")
                        }
                        if !offsetSuffix.isEmpty {
                            parts.append(offsetSuffix)
                        }
                        if let angleSummary = options.angleSummary, !angleSummary.isEmpty {
                            parts.append(angleSummary)
                        }
                        let rightAttr = NSAttributedString(string: parts.joined(separator: " · "), attributes: hudTextAttrs)
                        UIGraphicsPushContext(cg)
                        let rightSize = rightAttr.size()
                        rightAttr.draw(at: CGPoint(
                            x: hudRectUI.maxX - hudPad - rightSize.width,
                            y: hudRectUI.midY - rightSize.height / 2
                        ))
                        UIGraphicsPopContext()
                        cg.restoreGState()
                    }
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                }

                return buffer
            }
        }

        let total = Double(max(1, plan.frames.count))
        do {
            for (i, slot) in plan.frames.enumerated() {
                try Task.checkCancellation()
                try await waitUntilReady()
                guard let buffer = renderNextFrame(slot: slot) else {
                    throw ExportError.writerFailed("buffer allocation failed")
                }
                let pts = CMTime(value: slot.outputPtsUs, timescale: 1_000_000)
                guard adaptor.append(buffer, withPresentationTime: pts) else {
                    throw ExportError.writerFailed(writer.error?.localizedDescription ?? "append failed")
                }
                progress(Double(i + 1) / total)
            }
            guard writer.status == .writing else {
                throw ExportError.writerFailed(writer.error?.localizedDescription ?? "writer failed")
            }
            input.markAsFinished()
        } catch {
            if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
            readerA?.cancel()
            readerB?.cancel()
            throw error
        }

        await writer.finishWriting()
        if Task.isCancelled { throw CancellationError() }
        guard writer.status == .completed else {
            throw ExportError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
        keep = true
        return outURL
    }

    private static func makeStaticOverlayCI(
        size: CGSize,
        mediaRectUI: CGRect,
        paneAUI: CGRect,
        paneBUI: CGRect,
        sourceSizeA: CGSize,
        sourceSizeB: CGSize,
        hudRectUI: CGRect,
        options: DualVideoRenderOptions
    ) -> CIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            DualVideoCompositor.drawAnglesForPane(
                cgContext: cg, sourceSize: sourceSizeA, in: paneAUI,
                viewport: options.viewportA, angles: options.anglesA, locale: options.locale
            )
            DualVideoCompositor.drawAnglesForPane(
                cgContext: cg, sourceSize: sourceSizeB, in: paneBUI,
                viewport: options.viewportB, angles: options.anglesB, locale: options.locale
            )
            if let overlay = options.referenceOverlay, overlay.isActive {
                if options.layout == .overlay {
                    AngleReferenceOverlayDrawing.draw(cgContext: cg, rect: mediaRectUI, overlay: overlay)
                } else {
                    AngleReferenceOverlayDrawing.draw(cgContext: cg, rect: paneAUI, overlay: overlay)
                    AngleReferenceOverlayDrawing.draw(cgContext: cg, rect: paneBUI, overlay: overlay)
                }
            }
            if options.layout == .overlay {
                let frac = CGFloat(min(1, max(0, options.wipeFraction)))
                if options.overlayBlend == .wipeVertical {
                    let splitX = mediaRectUI.width * frac
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fill(CGRect(x: splitX - 1, y: 0, width: 2, height: mediaRectUI.height))
                } else if options.overlayBlend == .wipeHorizontal {
                    let splitY = mediaRectUI.height * frac
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fill(CGRect(x: 0, y: splitY - 1, width: mediaRectUI.width, height: 2))
                }
            }
            if options.showHud {
                DualVideoCompositor.drawHudBackgroundAndLabels(
                    cgContext: cg, rect: hudRectUI, labelA: options.labelA, labelB: options.labelB
                )
            }
        }
        return image.cgImage.map { CIImage(cgImage: $0) }
    }
}
#endif
