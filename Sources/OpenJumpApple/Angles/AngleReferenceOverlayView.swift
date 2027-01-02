#if os(iOS)
import CoreGraphics
import SwiftUI
import UIKit
import OpenJumpCore

/// Shared SwiftUI + CoreGraphics drawing routines for Kinovea-style reference
/// guides (vertical plumb line, horizontal level, and grid) and reusable
/// CoreGraphics angle overlays for annotated video export.
enum AngleReferenceOverlayDrawing {
    static let plumbHitRadius: CGFloat = 28

    static func plumbHandleCanvasPoint(
        displayedRect: CGRect,
        overlay: AngleReferenceOverlay
    ) -> CGPoint? {
        guard overlay.hasPlumb, displayedRect.width > 0, displayedRect.height > 0 else { return nil }
        let x = overlay.showPlumbVertical
            ? displayedRect.minX + displayedRect.width * overlay.plumbNormalizedX
            : displayedRect.midX
        let y = overlay.showPlumbHorizontal
            ? displayedRect.minY + displayedRect.height * overlay.plumbNormalizedY
            : displayedRect.midY
        return CGPoint(x: x, y: y)
    }

    static func hitTestPlumbHandle(
        _ point: CGPoint,
        displayedRect: CGRect,
        overlay: AngleReferenceOverlay
    ) -> Bool {
        guard overlay.hasPlumb, displayedRect.width > 0, displayedRect.height > 0 else { return false }
        if let handle = plumbHandleCanvasPoint(displayedRect: displayedRect, overlay: overlay),
           hypot(point.x - handle.x, point.y - handle.y) <= plumbHitRadius {
            return true
        }
        if overlay.showPlumbVertical {
            let lineX = displayedRect.minX + displayedRect.width * overlay.plumbNormalizedX
            if abs(point.x - lineX) <= 18 && point.y >= displayedRect.minY && point.y <= displayedRect.maxY {
                return true
            }
        }
        if overlay.showPlumbHorizontal {
            let lineY = displayedRect.minY + displayedRect.height * overlay.plumbNormalizedY
            if abs(point.y - lineY) <= 18 && point.x >= displayedRect.minX && point.x <= displayedRect.maxX {
                return true
            }
        }
        return false
    }

    static func draw(
        context: GraphicsContext,
        displayedRect: CGRect,
        overlay: AngleReferenceOverlay,
        accent: Color
    ) {
        guard overlay.isActive, displayedRect.width > 1, displayedRect.height > 1 else { return }

        if overlay.showGrid {
            let divisions = max(2, overlay.gridDivisions)
            var gridPath = Path()
            for step in 1..<divisions {
                let frac = CGFloat(step) / CGFloat(divisions)
                let x = displayedRect.minX + displayedRect.width * frac
                gridPath.move(to: CGPoint(x: x, y: displayedRect.minY))
                gridPath.addLine(to: CGPoint(x: x, y: displayedRect.maxY))
                let y = displayedRect.minY + displayedRect.height * frac
                gridPath.move(to: CGPoint(x: displayedRect.minX, y: y))
                gridPath.addLine(to: CGPoint(x: displayedRect.maxX, y: y))
            }
            context.stroke(gridPath, with: .color(.black.opacity(0.28)), lineWidth: 2)
            context.stroke(gridPath, with: .color(.white.opacity(0.38)), lineWidth: 0.75)
        }

        let dashStyle = StrokeStyle(lineWidth: 1.75, lineCap: .round, dash: [7, 5])
        let haloStyle = StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [7, 5])

        if overlay.showPlumbVertical {
            let x = displayedRect.minX + displayedRect.width * overlay.plumbNormalizedX
            var line = Path()
            line.move(to: CGPoint(x: x, y: displayedRect.minY))
            line.addLine(to: CGPoint(x: x, y: displayedRect.maxY))
            context.stroke(line, with: .color(.black.opacity(0.55)), style: haloStyle)
            context.stroke(line, with: .color(accent.opacity(0.95)), style: dashStyle)
        }

        if overlay.showPlumbHorizontal {
            let y = displayedRect.minY + displayedRect.height * overlay.plumbNormalizedY
            var line = Path()
            line.move(to: CGPoint(x: displayedRect.minX, y: y))
            line.addLine(to: CGPoint(x: displayedRect.maxX, y: y))
            context.stroke(line, with: .color(.black.opacity(0.55)), style: haloStyle)
            context.stroke(line, with: .color(accent.opacity(0.95)), style: dashStyle)
        }

        if let handle = plumbHandleCanvasPoint(displayedRect: displayedRect, overlay: overlay) {
            let r: CGFloat = 10
            let circle = Path(ellipseIn: CGRect(x: handle.x - r, y: handle.y - r, width: r * 2, height: r * 2))
            context.fill(circle, with: .color(.black.opacity(0.45)))
            context.stroke(circle, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
            let dotR: CGFloat = 2.5
            let dot = Path(ellipseIn: CGRect(x: handle.x - dotR, y: handle.y - dotR, width: dotR * 2, height: dotR * 2))
            context.fill(dot, with: .color(accent))
        }
    }

    static func draw(
        cgContext: CGContext,
        rect: CGRect,
        overlay: AngleReferenceOverlay,
        accent: UIColor = UIColor(red: 0.40, green: 0.82, blue: 0.70, alpha: 1),
        viewportRect: CGRect? = nil
    ) {
        let bounds = viewportRect ?? rect
        guard overlay.isActive, rect.width > 1, rect.height > 1, bounds.width > 1, bounds.height > 1 else { return }
        cgContext.saveGState()
        cgContext.clip(to: bounds)
        let scale = max(1.0, min(bounds.width, bounds.height) / 540.0)

        if overlay.showGrid {
            let divisions = max(2, overlay.gridDivisions)
            let gridPath = CGMutablePath()
            for step in 1..<divisions {
                let frac = CGFloat(step) / CGFloat(divisions)
                let x = rect.minX + rect.width * frac
                gridPath.move(to: CGPoint(x: x, y: rect.minY))
                gridPath.addLine(to: CGPoint(x: x, y: rect.maxY))
                let y = rect.minY + rect.height * frac
                gridPath.move(to: CGPoint(x: rect.minX, y: y))
                gridPath.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            cgContext.addPath(gridPath)
            cgContext.setStrokeColor(UIColor.black.withAlphaComponent(0.28).cgColor)
            cgContext.setLineWidth(2.0 * scale)
            cgContext.strokePath()
            cgContext.addPath(gridPath)
            cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.38).cgColor)
            cgContext.setLineWidth(0.9 * scale)
            cgContext.strokePath()
        }

        let dash: [CGFloat] = [8 * scale, 6 * scale]
        let plumbPath = CGMutablePath()
        if overlay.showPlumbVertical {
            let x = rect.minX + rect.width * overlay.plumbNormalizedX
            plumbPath.move(to: CGPoint(x: x, y: rect.minY))
            plumbPath.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        if overlay.showPlumbHorizontal {
            let y = rect.minY + rect.height * overlay.plumbNormalizedY
            plumbPath.move(to: CGPoint(x: rect.minX, y: y))
            plumbPath.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        if !plumbPath.isEmpty {
            cgContext.setLineCap(.round)
            cgContext.setLineDash(phase: 0, lengths: dash)
            cgContext.addPath(plumbPath)
            cgContext.setStrokeColor(UIColor.black.withAlphaComponent(0.55).cgColor)
            cgContext.setLineWidth(3.6 * scale)
            cgContext.strokePath()
            cgContext.addPath(plumbPath)
            cgContext.setStrokeColor(accent.withAlphaComponent(0.95).cgColor)
            cgContext.setLineWidth(1.9 * scale)
            cgContext.strokePath()
        }
        cgContext.restoreGState()
    }

    /// Reusable CoreGraphics angle overlay renderer (top-down UIKit coordinates).
    /// Scales stroke widths, marker circles, and pill labels cleanly to video resolution.
    static func drawAngles(
        cgContext: CGContext,
        angles: [OpenJumpCore.Angle],
        sourceSize: CGSize,
        targetRect: CGRect,
        formula: AngleReadingFormula,
        darkPill: Bool = true,
        locale: Locale,
        avoidRects: [CGRect] = [],
        viewportRect: CGRect? = nil
    ) {
        let bounds = viewportRect ?? targetRect
        let srcW = max(Double(sourceSize.width), 1)
        let srcH = max(Double(sourceSize.height), 1)
        let scale = max(1.0, min(bounds.width, bounds.height) / 540.0)
        let lineWidth = 3.0 * scale
        let arcWidth = 2.4 * scale
        let markerRadius = 6.5 * scale
        let fontSize = max(13.0, min(bounds.width, bounds.height) * 0.036)

        func mapPoint(_ point: AnglePoint) -> CGPoint {
            let mapped = AngleImageCoordinateMap.canvasPoint(
                point,
                sourceWidth: srcW,
                sourceHeight: srcH,
                originX: Double(targetRect.minX),
                originY: Double(targetRect.minY),
                drawnWidth: Double(targetRect.width),
                drawnHeight: Double(targetRect.height)
            )
            return CGPoint(x: CGFloat(mapped.x), y: CGFloat(mapped.y))
        }

        cgContext.saveGState()
        UIGraphicsPushContext(cgContext)
        defer {
            UIGraphicsPopContext()
            cgContext.restoreGState()
        }

        var placedPills: [CGRect] = avoidRects
        for angle in angles where angle.visible {
            let color = AngleColorCoding.uiColor(fromArgb: angle.colorArgb)
            let a = mapPoint(angle.markers.a)
            let b = mapPoint(angle.markers.b)
            let c = mapPoint(angle.markers.c)

            cgContext.setLineCap(.round)
            // Subtle dark halo for legibility over bright backgrounds.
            cgContext.setStrokeColor(UIColor.black.withAlphaComponent(0.45).cgColor)
            cgContext.setLineWidth(lineWidth + 2.5 * scale)
            cgContext.move(to: b); cgContext.addLine(to: a); cgContext.strokePath()
            cgContext.move(to: b); cgContext.addLine(to: c); cgContext.strokePath()

            cgContext.setStrokeColor(color.cgColor)
            cgContext.setLineWidth(lineWidth)
            cgContext.move(to: b); cgContext.addLine(to: a); cgContext.strokePath()
            cgContext.move(to: b); cgContext.addLine(to: c); cgContext.strokePath()

            let radius = min(46.0 * scale, min(hypot(a.x - b.x, a.y - b.y), hypot(c.x - b.x, c.y - b.y)) * 0.45)
            if radius > 3 {
                let start = atan2(a.y - b.y, a.x - b.x)
                var delta = atan2(c.y - b.y, c.x - b.x) - start
                while delta > .pi { delta -= 2 * .pi }
                while delta < -.pi { delta += 2 * .pi }
                cgContext.setStrokeColor(color.cgColor)
                cgContext.setLineWidth(arcWidth)
                cgContext.addArc(center: b, radius: radius, startAngle: start, endAngle: start + delta, clockwise: delta < 0)
                cgContext.strokePath()
            }

            for point in [a, b, c] {
                let circleRect = CGRect(
                    x: point.x - markerRadius,
                    y: point.y - markerRadius,
                    width: markerRadius * 2,
                    height: markerRadius * 2
                )
                cgContext.setFillColor(color.cgColor)
                cgContext.fillEllipse(in: circleRect)
                cgContext.setStrokeColor(UIColor.white.cgColor)
                cgContext.setLineWidth(1.5 * scale)
                cgContext.strokeEllipse(in: circleRect)
            }

            if let reading = AngleClinicalMath.evaluate(angle: angle, formula: formula) {
                let degreeText = reading.displayDegrees.formatted(
                    .number.precision(.fractionLength(0...1)).locale(locale)
                ) + "°"
                let labelText = "\(angle.name) · \(degreeText)"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
                    .foregroundColor: darkPill ? UIColor.white : UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1),
                ]
                let attr = NSAttributedString(string: labelText, attributes: attrs)
                let textBounds = attr.boundingRect(
                    with: CGSize(width: bounds.width * 0.55, height: bounds.height * 0.2),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                let padX = 8.0 * scale
                let padY = 4.0 * scale
                let pillW = textBounds.width + padX * 2
                let pillH = textBounds.height + padY * 2
                let margin = 6.0 * scale
                let offset = 16.0 * scale
                let candidates: [CGPoint] = [
                    CGPoint(x: b.x + offset, y: b.y - pillH - offset * 0.7),
                    CGPoint(x: b.x - pillW - offset, y: b.y - pillH - offset * 0.7),
                    CGPoint(x: b.x + offset, y: b.y + offset * 0.7),
                    CGPoint(x: b.x - pillW - offset, y: b.y + offset * 0.7),
                    CGPoint(x: b.x + offset * 1.4, y: b.y - pillH * 0.5),
                    CGPoint(x: b.x - pillW * 0.5, y: b.y - pillH - offset * 1.6),
                ]
                func clampPill(_ origin: CGPoint) -> CGRect {
                    let x = min(max(origin.x, bounds.minX + margin), max(bounds.minX + margin, bounds.maxX - pillW - margin))
                    let y = min(max(origin.y, bounds.minY + margin), max(bounds.minY + margin, bounds.maxY - pillH - margin))
                    return CGRect(x: x, y: y, width: pillW, height: pillH)
                }
                var bestPill = clampPill(candidates[0])
                var bestOverlap: CGFloat = .infinity
                for origin in candidates {
                    let candidate = clampPill(origin)
                    var overlapArea: CGFloat = 0
                    for existing in placedPills {
                        let inter = candidate.intersection(existing)
                        if !inter.isNull && !inter.isEmpty {
                            overlapArea += inter.width * inter.height
                        }
                    }
                    if overlapArea == 0 {
                        bestPill = candidate
                        bestOverlap = 0
                        break
                    }
                    if overlapArea < bestOverlap {
                        bestOverlap = overlapArea
                        bestPill = candidate
                    }
                }
                placedPills.append(bestPill)
                let pill = bestPill
                let lx = pill.minX + padX
                let ly = pill.minY + padY
                let pillPath = UIBezierPath(roundedRect: pill, cornerRadius: 7 * scale)
                cgContext.setFillColor(
                    (darkPill ? UIColor.black.withAlphaComponent(0.76) : UIColor.white.withAlphaComponent(0.9)).cgColor
                )
                cgContext.addPath(pillPath.cgPath)
                cgContext.fillPath()
                cgContext.setStrokeColor(color.cgColor)
                cgContext.setLineWidth(1.5 * scale)
                cgContext.addPath(pillPath.cgPath)
                cgContext.strokePath()
                attr.draw(in: CGRect(x: lx, y: ly, width: textBounds.width, height: textBounds.height))
            }
        }
    }
}

/// Crisp iOS-16-safe icon for vertical plumb / horizontal level buttons.
struct PlumbLineIcon: View {
    let vertical: Bool
    var body: some View {
        Canvas { context, size in
            var path = Path()
            if vertical {
                let x = size.width / 2
                path.move(to: CGPoint(x: x, y: 2))
                path.addLine(to: CGPoint(x: x, y: size.height - 2))
            } else {
                let y = size.height / 2
                path.move(to: CGPoint(x: 2, y: y))
                path.addLine(to: CGPoint(x: size.width - 2, y: y))
            }
            context.stroke(
                path,
                with: .foreground,
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 3])
            )
            let dot = CGRect(
                x: size.width / 2 - 2.5,
                y: size.height / 2 - 2.5,
                width: 5,
                height: 5
            )
            context.fill(Path(ellipseIn: dot), with: .foreground)
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

/// Precision hollow Kinovea reticle so the anatomical landmark pixel underneath
/// remains completely visible during placement and fine adjustment.
struct AnglePrecisionReticle: View {
    let color: Color
    var label: String? = nil
    var diameter: CGFloat = 24
    var showHalo: Bool = true

    var body: some View {
        ZStack {
            if showHalo {
                Circle()
                    .stroke(Color.black.opacity(0.65), lineWidth: 3.5)
                    .frame(width: diameter, height: diameter)
            }
            Circle()
                .stroke(color, lineWidth: 2)
                .frame(width: diameter, height: diameter)
            Rectangle()
                .fill(color)
                .frame(width: 6, height: 1.5)
                .offset(x: -(diameter / 2 + 2))
            Rectangle()
                .fill(color)
                .frame(width: 6, height: 1.5)
                .offset(x: diameter / 2 + 2)
            Rectangle()
                .fill(color)
                .frame(width: 1.5, height: 6)
                .offset(y: -(diameter / 2 + 2))
            Rectangle()
                .fill(color)
                .frame(width: 1.5, height: 6)
                .offset(y: diameter / 2 + 2)
            Circle()
                .fill(Color.black.opacity(0.75))
                .frame(width: 5, height: 5)
            Circle()
                .fill(color)
                .frame(width: 3, height: 3)
            if let label {
                Text(verbatim: label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(color.opacity(0.92), in: Capsule())
                    .overlay(Capsule().stroke(.black.opacity(0.35), lineWidth: 0.5))
                    .offset(x: diameter * 0.62, y: -diameter * 0.62)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Shared SwiftUI + CoreGraphics renderer for Kinovea-style tracked point trails.
enum AngleTrackDrawing {
    static func draw(
        context: GraphicsContext,
        displayedRect: CGRect,
        tracks: [AnglePointTrack],
        currentPtsUs: Int64,
        mode: AngleTrailMode,
        selectedTrackId: UUID?
    ) {
        guard displayedRect.width > 1, displayedRect.height > 1 else { return }

        func mapPoint(_ xNorm: Double, _ yNorm: Double) -> CGPoint {
            CGPoint(
                x: displayedRect.minX + displayedRect.width * xNorm,
                y: displayedRect.minY + displayedRect.height * yNorm
            )
        }

        for track in tracks where track.visible {
            let color = AngleColorCoding.color(fromArgb: track.colorArgb)
            let isSelected = track.id == selectedTrackId
            let trail = track.trailSamples(atPtsUs: currentPtsUs, mode: mode)
            let lineWidth: CGFloat = isSelected ? 3.0 : 2.2

            if trail.count >= 2 {
                // Draw subtle dark halo for full trail.
                var fullPath = Path()
                fullPath.move(to: mapPoint(trail[0].normalizedX, trail[0].normalizedY))
                for s in trail.dropFirst() {
                    fullPath.addLine(to: mapPoint(s.normalizedX, s.normalizedY))
                }
                context.stroke(
                    fullPath,
                    with: .color(.black.opacity(0.45)),
                    style: StrokeStyle(lineWidth: lineWidth + 2.0, lineCap: .round, lineJoin: .round)
                )

                // Batched fading opacity bands in tail mode (at most 8 stroke calls).
                if mode == .tail {
                    let count = trail.count - 1
                    let bandCount = min(count, 8)
                    for band in 0..<bandCount {
                        let startIdx = (band * count) / bandCount
                        let endIdx = ((band + 1) * count) / bandCount
                        guard startIdx < endIdx else { continue }
                        var bandPath = Path()
                        bandPath.move(to: mapPoint(trail[startIdx].normalizedX, trail[startIdx].normalizedY))
                        for i in (startIdx + 1)...endIdx {
                            bandPath.addLine(to: mapPoint(trail[i].normalizedX, trail[i].normalizedY))
                        }
                        let avgMid = (Double(startIdx + endIdx) * 0.5) / Double(count)
                        context.stroke(
                            bandPath,
                            with: .color(color.opacity(0.28 + 0.72 * avgMid)),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                        )
                    }
                } else {
                    context.stroke(
                        fullPath,
                        with: .color(color.opacity(0.92)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                    )
                }
            }

            if let pt = track.interpolatedNormalizedPoint(atPtsUs: currentPtsUs) {
                let c = mapPoint(pt.x, pt.y)
                let r: CGFloat = isSelected ? 12 : 10
                let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                context.stroke(ring, with: .color(.black.opacity(0.65)), lineWidth: 3.5)
                context.stroke(ring, with: .color(color), lineWidth: 2)
                var ticks = Path()
                ticks.move(to: CGPoint(x: c.x - r - 4, y: c.y))
                ticks.addLine(to: CGPoint(x: c.x - r + 2, y: c.y))
                ticks.move(to: CGPoint(x: c.x + r - 2, y: c.y))
                ticks.addLine(to: CGPoint(x: c.x + r + 4, y: c.y))
                ticks.move(to: CGPoint(x: c.x, y: c.y - r - 4))
                ticks.addLine(to: CGPoint(x: c.x, y: c.y - r + 2))
                ticks.move(to: CGPoint(x: c.x, y: c.y + r - 2))
                ticks.addLine(to: CGPoint(x: c.x, y: c.y + r + 4))
                context.stroke(ticks, with: .color(color), lineWidth: 1.5)
                let dot = Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4))
                context.fill(dot, with: .color(color))
            }
        }
    }

    static func draw(
        cgContext: CGContext,
        rect: CGRect,
        tracks: [AnglePointTrack],
        currentPtsUs: Int64,
        mode: AngleTrailMode
    ) {
        guard !tracks.isEmpty, rect.width > 1, rect.height > 1 else { return }
        let scale = max(1.0, min(rect.width, rect.height) / 540.0)
        cgContext.saveGState()
        cgContext.clip(to: rect)
        cgContext.setLineCap(.round)
        cgContext.setLineJoin(.round)

        func mapPoint(_ xNorm: Double, _ yNorm: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * xNorm, y: rect.minY + rect.height * yNorm)
        }

        for track in tracks where track.visible {
            let color = AngleColorCoding.uiColor(fromArgb: track.colorArgb)
            let trail = track.trailSamples(atPtsUs: currentPtsUs, mode: mode)
            let lineWidth = 2.6 * scale

            if trail.count >= 2 {
                let path = CGMutablePath()
                path.move(to: mapPoint(trail[0].normalizedX, trail[0].normalizedY))
                for s in trail.dropFirst() {
                    path.addLine(to: mapPoint(s.normalizedX, s.normalizedY))
                }
                cgContext.addPath(path)
                cgContext.setStrokeColor(UIColor.black.withAlphaComponent(0.45).cgColor)
                cgContext.setLineWidth(lineWidth + 2.0 * scale)
                cgContext.strokePath()

                if mode == .tail {
                    let count = trail.count - 1
                    for i in 0..<count {
                        let frac = CGFloat(i + 1) / CGFloat(count)
                        cgContext.setStrokeColor(color.withAlphaComponent(0.28 + 0.72 * frac).cgColor)
                        cgContext.setLineWidth(lineWidth)
                        cgContext.move(to: mapPoint(trail[i].normalizedX, trail[i].normalizedY))
                        cgContext.addLine(to: mapPoint(trail[i + 1].normalizedX, trail[i + 1].normalizedY))
                        cgContext.strokePath()
                    }
                } else {
                    cgContext.addPath(path)
                    cgContext.setStrokeColor(color.withAlphaComponent(0.92).cgColor)
                    cgContext.setLineWidth(lineWidth)
                    cgContext.strokePath()
                }
            }

            if let pt = track.interpolatedNormalizedPoint(atPtsUs: currentPtsUs) {
                let c = mapPoint(pt.x, pt.y)
                let r = 10.0 * scale
                let ellipse = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                cgContext.setStrokeColor(UIColor.black.withAlphaComponent(0.65).cgColor)
                cgContext.setLineWidth(3.5 * scale)
                cgContext.strokeEllipse(in: ellipse)
                cgContext.setStrokeColor(color.cgColor)
                cgContext.setLineWidth(2.0 * scale)
                cgContext.strokeEllipse(in: ellipse)
                let dotR = 2.5 * scale
                cgContext.setFillColor(color.cgColor)
                cgContext.fillEllipse(in: CGRect(x: c.x - dotR, y: c.y - dotR, width: dotR * 2, height: dotR * 2))
            }
        }
        cgContext.restoreGState()
    }

    static func hitTestTrack(
        atCanvasPoint point: CGPoint,
        displayedRect: CGRect,
        tracks: [AnglePointTrack],
        currentPtsUs: Int64,
        hitRadius: CGFloat = 26
    ) -> UUID? {
        guard displayedRect.width > 1, displayedRect.height > 1 else { return nil }
        var closest: (id: UUID, distance: CGFloat)?
        for track in tracks where track.visible {
            guard let pt = track.interpolatedNormalizedPoint(atPtsUs: currentPtsUs) else { continue }
            let cx = displayedRect.minX + displayedRect.width * pt.x
            let cy = displayedRect.minY + displayedRect.height * pt.y
            let dist = hypot(point.x - cx, point.y - cy)
            if dist <= hitRadius {
                if let current = closest {
                    if dist < current.distance { closest = (track.id, dist) }
                } else {
                    closest = (track.id, dist)
                }
            }
        }
        return closest?.id
    }
}
#endif
