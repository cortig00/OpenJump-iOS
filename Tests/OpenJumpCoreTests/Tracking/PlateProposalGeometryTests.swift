import XCTest
@testable import OpenJumpCore

final class PlateProposalGeometryTests: XCTestCase {
    private func ellipsePoint(
        center: (Double, Double), major: Double, minor: Double, angle: Double, t: Double
    ) -> ImagePoint {
        let x = (major / 2.0) * cos(t)
        let y = (minor / 2.0) * sin(t)
        return ImagePoint(
            x: center.0 + x * cos(angle) - y * sin(angle),
            y: center.1 + x * sin(angle) + y * cos(angle)
        )
    }

    private func assertFitsInside(_ fit: FittedPlateEllipse, width: Int, height: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(fit.majorAxisPx, fit.minorAxisPx, file: file, line: line)
        XCTAssertGreaterThanOrEqual(fit.minorAxisPx, 8.0, file: file, line: line)
        let hyp = EllipseHypothesis(
            center: TrackingPoint(x: fit.center.x, y: fit.center.y),
            majorRadius: fit.majorAxisPx / 2.0,
            minorRadius: fit.minorAxisPx / 2.0,
            angleRadians: fit.angleRadians
        )
        XCTAssertTrue(hyp.isWithinFrame(width: width, height: height, edgeTolerancePx: 1e-3), file: file, line: line)
    }

    func testBoundedProposalAndEllipseClampInsideFrame() throws {
        let proposal = try XCTUnwrap(PlateProposalGeometry.boundedProposalGeometry(
            center: ImagePoint(x: -100, y: 999), requestedDiameterPx: 5, width: 640, height: 480
        ))
        XCTAssertEqual(proposal.diameterPx, 8)
        XCTAssertEqual(proposal.center, ImagePoint(x: 4, y: 475))

        let huge = try XCTUnwrap(PlateProposalGeometry.boundedProposalGeometry(
            center: ImagePoint(x: 320, y: 240), requestedDiameterPx: 5_000, width: 640, height: 480
        ))
        XCTAssertEqual(huge.diameterPx, 479)
        XCTAssertEqual(huge.center, ImagePoint(x: 320, y: 239.5))

        let ellipse = try XCTUnwrap(PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: 100, y: 50),
            requestedMajorAxisPx: 10_000,
            requestedMinorAxisPx: 5_000,
            angleRadians: .pi / 6,
            width: 640,
            height: 480
        ))
        let fit = FittedPlateEllipse(
            center: ellipse.center, majorAxisPx: ellipse.majorAxisPx,
            minorAxisPx: ellipse.minorAxisPx, angleRadians: .pi / 6
        )
        assertFitsInside(fit, width: 640, height: 480)
        XCTAssertEqual(ellipse.minorAxisPx / ellipse.majorAxisPx, 0.5, accuracy: 1e-6)

        // Extreme ratio is clamped to the supported 0.45 floor.
        let flat = try XCTUnwrap(PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: 320, y: 240),
            requestedMajorAxisPx: 200, requestedMinorAxisPx: 10,
            angleRadians: 0, width: 640, height: 480
        ))
        XCTAssertEqual(flat.minorAxisPx / flat.majorAxisPx, 0.45, accuracy: 1e-9)

        XCTAssertNil(PlateProposalGeometry.boundedProposalGeometry(
            center: ImagePoint(x: 5, y: 5), requestedDiameterPx: 20, width: 8, height: 8
        ))
        XCTAssertNil(PlateProposalGeometry.boundedProposalGeometry(
            center: ImagePoint(x: .nan, y: 5), requestedDiameterPx: 20, width: 640, height: 480
        ))
        XCTAssertNil(PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: 3, y: 3), requestedMajorAxisPx: 20, requestedMinorAxisPx: 20,
            angleRadians: 0, width: 8, height: 8
        ))
        XCTAssertNotNil(PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: 7.5, y: 7.5), requestedMajorAxisPx: 20, requestedMinorAxisPx: 20,
            angleRadians: 0, width: 16, height: 16
        ))
        XCTAssertNil(PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: 50, y: 50), requestedMajorAxisPx: 20, requestedMinorAxisPx: 20,
            angleRadians: .infinity, width: 100, height: 100
        ))
    }

    func testAngleNormalizeAndSnap() {
        let pi = Double.pi
        XCTAssertEqual(PlateProposalGeometry.normalizeEllipseAngleRadians(pi), 0, accuracy: 1e-12)
        XCTAssertEqual(PlateProposalGeometry.normalizeEllipseAngleRadians(pi * 0.75), -pi * 0.25, accuracy: 1e-12)
        XCTAssertEqual(PlateProposalGeometry.normalizeEllipseAngleRadians(-pi / 2.0), pi / 2.0, accuracy: 1e-12)
        XCTAssertEqual(PlateProposalGeometry.normalizeEllipseAngleRadians(.nan), 0)

        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(0.02), 0)
        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(0.055), 0)
        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(0.08), 0.08, accuracy: 1e-12)
        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(pi / 2.0 - 0.05), pi / 2.0)
        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(-pi / 2.0 + 0.02), pi / 2.0)
        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(-0.04), 0)
        XCTAssertEqual(PlateProposalGeometry.snapPlateAngleRadians(1.2), 1.2, accuracy: 1e-12)
    }

    func testNormalizeAxesSwapsAndClampsMinimums() {
        let swapped = PlateProposalGeometry.normalizeEllipseAxes(
            axis1DiameterPx: 40, axis2DiameterPx: 100, axis1AngleRadians: 0.2
        )
        XCTAssertEqual(swapped.majorAxisPx, 100)
        XCTAssertEqual(swapped.minorAxisPx, 40)
        XCTAssertEqual(swapped.angleRadians, PlateProposalGeometry.normalizeEllipseAngleRadians(0.2 + .pi / 2.0), accuracy: 1e-12)

        let floor = PlateProposalGeometry.normalizeEllipseAxes(
            axis1DiameterPx: -5, axis2DiameterPx: 2, axis1AngleRadians: 0
        )
        XCTAssertEqual(floor.majorAxisPx, 8)
        XCTAssertEqual(floor.minorAxisPx, 8)
        let nan = PlateProposalGeometry.normalizeEllipseAxes(
            axis1DiameterPx: .nan, axis2DiameterPx: .infinity, axis1AngleRadians: .nan
        )
        XCTAssertEqual(nan.majorAxisPx, 8)
    }

    func testFitCircleFromFourCardinalPoints() throws {
        let center = (200.0, 150.0)
        let radius = 60.0
        let points = [
            ImagePoint(x: center.0 + radius, y: center.1),
            ImagePoint(x: center.0, y: center.1 + radius),
            ImagePoint(x: center.0 - radius, y: center.1),
            ImagePoint(x: center.0, y: center.1 - radius),
        ]
        let fit = try XCTUnwrap(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            points, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertEqual(fit.center.x, center.0, accuracy: 1e-9)
        XCTAssertEqual(fit.center.y, center.1, accuracy: 1e-9)
        XCTAssertEqual(fit.majorAxisPx, radius * 2, accuracy: 1e-9)
        XCTAssertEqual(fit.minorAxisPx, radius * 2, accuracy: 1e-9)
        assertFitsInside(fit, width: 640, height: 480)
    }

    func testFitRotatedEllipseFromFourAxisPoints() throws {
        let center = (320.0, 220.0)
        let major = 180.0
        let minor = 90.0
        let angle = 30.0 * .pi / 180.0
        let points = [0.0, .pi / 2.0, .pi, 3.0 * .pi / 2.0].map {
            ellipsePoint(center: center, major: major, minor: minor, angle: angle, t: $0)
        }
        let fit = try XCTUnwrap(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            points, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertEqual(fit.center.x, center.0, accuracy: 1e-6)
        XCTAssertEqual(fit.center.y, center.1, accuracy: 1e-6)
        XCTAssertEqual(fit.majorAxisPx, major, accuracy: 1e-6)
        XCTAssertEqual(fit.minorAxisPx, minor, accuracy: 1e-6)
        XCTAssertEqual(fit.angleRadians, angle, accuracy: 1e-6)
        assertFitsInside(fit, width: 640, height: 480)
    }

    func testFitAlgebraicFromSixNoisyPoints() throws {
        let center = (300.0, 230.0)
        let major = 200.0
        let minor = 110.0
        let angle = 30.0 * .pi / 180.0
        let noise: [(Double, Double)] = [
            (0.6, -0.4), (-0.5, 0.7), (0.4, 0.5), (-0.6, -0.3), (0.3, -0.6), (-0.4, 0.4),
        ]
        let points = (0..<6).map { index -> ImagePoint in
            let t = Double(index) * .pi / 3.0
            let p = ellipsePoint(center: center, major: major, minor: minor, angle: angle, t: t)
            return ImagePoint(x: p.x + noise[index].0, y: p.y + noise[index].1)
        }
        let fit = try XCTUnwrap(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            points, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertEqual(fit.center.x, center.0, accuracy: 3.0)
        XCTAssertEqual(fit.center.y, center.1, accuracy: 3.0)
        XCTAssertEqual(fit.majorAxisPx, major, accuracy: 8.0)
        XCTAssertEqual(fit.minorAxisPx, minor, accuracy: 8.0)
        XCTAssertEqual(fit.angleRadians, angle, accuracy: 0.08)
        assertFitsInside(fit, width: 640, height: 480)
    }

    func testFitClampsOversizedEllipseAndRejectsDegenerateInputs() throws {
        let huge = [0.0, .pi / 2.0, .pi, 3.0 * .pi / 2.0].map {
            ellipsePoint(center: (320, 240), major: 5_000, minor: 2_500, angle: 0.2, t: $0)
        }
        let fit = try XCTUnwrap(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            huge, frameWidth: 640, frameHeight: 480
        ))
        assertFitsInside(fit, width: 640, height: 480)

        let collinear = [
            ImagePoint(x: 10, y: 10), ImagePoint(x: 30, y: 10),
            ImagePoint(x: 50, y: 10), ImagePoint(x: 70, y: 10),
        ]
        XCTAssertNil(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            collinear, frameWidth: 640, frameHeight: 480
        ))
        let tooClose = [
            ImagePoint(x: 100, y: 100), ImagePoint(x: 101, y: 100),
            ImagePoint(x: 102, y: 101), ImagePoint(x: 102, y: 100),
        ]
        XCTAssertNil(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            tooClose, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertNil(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            [ImagePoint(x: 10, y: 10), ImagePoint(x: 20, y: 20), ImagePoint(x: 30, y: 10)],
            frameWidth: 640, frameHeight: 480
        ))
        XCTAssertNil(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            collinear, frameWidth: 15, frameHeight: 480
        ))
        XCTAssertNil(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            [ImagePoint(x: .nan, y: 10), ImagePoint(x: 20, y: 20), ImagePoint(x: 30, y: 10), ImagePoint(x: 40, y: 20)],
            frameWidth: 640, frameHeight: 480
        ))
    }

    func testDragModesAndGrabOffsets() {
        let geometry = PlateEllipseGeometry(
            center: ImagePoint(x: 200, y: 150), majorAxisPx: 160, minorAxisPx: 80, angleRadians: 0
        )
        let handle = PlateProposalGeometry.handlePoint(geometry)
        let minor = PlateProposalGeometry.minorHandlePoint(geometry)
        XCTAssertEqual(handle.x, 280, accuracy: 1e-9)
        XCTAssertEqual(handle.y, 150, accuracy: 1e-9)
        XCTAssertEqual(minor.x, 200, accuracy: 1e-9)
        XCTAssertEqual(minor.y, 110, accuracy: 1e-9)

        XCTAssertEqual(PlateProposalGeometry.dragMode(
            start: ImagePoint(x: 278, y: 151), center: geometry.center, handle: handle,
            minorHandle: minor, hitRadiusPx: 24, outerRadiusPx: 60
        ), .handle)
        XCTAssertEqual(PlateProposalGeometry.dragMode(
            start: ImagePoint(x: 200, y: 112), center: geometry.center, handle: handle,
            minorHandle: minor, hitRadiusPx: 24, outerRadiusPx: 60
        ), .minorHandle)
        XCTAssertEqual(PlateProposalGeometry.dragMode(
            start: ImagePoint(x: 204, y: 154), center: geometry.center, handle: handle,
            minorHandle: minor, hitRadiusPx: 24, outerRadiusPx: 60
        ), .center)
        XCTAssertNil(PlateProposalGeometry.dragMode(
            start: ImagePoint(x: 50, y: 50), center: geometry.center, handle: handle,
            minorHandle: minor, hitRadiusPx: 24, outerRadiusPx: 60
        ))
        XCTAssertNil(PlateProposalGeometry.dragMode(
            start: ImagePoint(x: 50, y: 50), center: geometry.center, handle: handle,
            minorHandle: nil, hitRadiusPx: .nan, outerRadiusPx: 60
        ))

        let offsets = PlateProposalGeometry.grabOffsets(geometry: geometry, grabPoint: ImagePoint(x: 280, y: 150))
        XCTAssertEqual(offsets.radiusOffsetPx, 0, accuracy: 1e-9)
        XCTAssertEqual(offsets.angleOffsetRadians, 0, accuracy: 1e-9)
        // Primary-handle grabs have zero minor projection; minorOffset is only
        // consumed by the minor-handle drag path.
        XCTAssertEqual(offsets.minorOffsetPx, 40, accuracy: 1e-9)
        let minorOffsets = PlateProposalGeometry.grabOffsets(geometry: geometry, grabPoint: minor)
        XCTAssertEqual(minorOffsets.radiusOffsetPx, 40, accuracy: 1e-9)
        XCTAssertEqual(minorOffsets.angleOffsetRadians, .pi / 2.0, accuracy: 1e-9)
        XCTAssertEqual(minorOffsets.minorOffsetPx, 0, accuracy: 1e-9)
    }

    func testDraggingMajorHandleRotatesSnapsAndCrossesOneToOne() throws {
        let start = PlateEllipseGeometry(
            center: ImagePoint(x: 200, y: 150), majorAxisPx: 160, minorAxisPx: 80, angleRadians: 0
        )
        let handle = PlateProposalGeometry.handlePoint(start)
        let grab = PlateProposalGeometry.grabOffsets(geometry: start, grabPoint: handle)

        let longer = PlateProposalGeometry.draggedMajorHandle(
            start: start, dragPoint: ImagePoint(x: 350, y: 150), offsets: grab
        )
        // With a fixed 80 px perpendicular diameter, the 0.45 ratio floor caps
        // the major axis at 80 / 0.45.
        XCTAssertEqual(longer.majorAxisPx, 80.0 / 0.45, accuracy: 1e-9)
        XCTAssertEqual(longer.minorAxisPx, 80, accuracy: 1e-9)
        XCTAssertEqual(longer.angleRadians, 0, accuracy: 1e-9)
        XCTAssertEqual(longer.center, start.center)

        // Within 3.5 degrees of vertical snaps to 90 degrees.
        let nearVertical = ImagePoint(x: 200 + 80 * cos(.pi / 2.0 - 0.03), y: 150 + 80 * sin(.pi / 2.0 - 0.03))
        let vertical = PlateProposalGeometry.draggedMajorHandle(
            start: start, dragPoint: nearVertical, offsets: grab
        )
        XCTAssertEqual(vertical.angleRadians, .pi / 2.0, accuracy: 1e-9)
        XCTAssertEqual(vertical.majorAxisPx, 160, accuracy: 1e-6)
        XCTAssertEqual(vertical.minorAxisPx, 80, accuracy: 1e-9)

        // Shrinking past the fixed perpendicular stays smooth and grows the
        // perpendicular diameter rather than collapsing.
        let crossed = PlateProposalGeometry.draggedMajorHandle(
            start: start, dragPoint: ImagePoint(x: 230, y: 150), offsets: grab
        )
        XCTAssertEqual(crossed.majorAxisPx, 80, accuracy: 1e-9)
        XCTAssertEqual(crossed.minorAxisPx, 60, accuracy: 1e-9)
        XCTAssertEqual(crossed.angleRadians, .pi / 2.0, accuracy: 1e-9)

        // Minimum ratio and minimum diameter clamps hold for extreme drags.
        let tiny = PlateProposalGeometry.draggedMajorHandle(
            start: start, dragPoint: ImagePoint(x: 200.5, y: 150), offsets: grab
        )
        XCTAssertEqual(tiny.majorAxisPx, 80, accuracy: 1e-9)
        XCTAssertEqual(tiny.minorAxisPx, 36, accuracy: 1e-9, "minor clamps to fixedPerp * 0.45 (and >= 8)")
    }

    func testDraggingMinorHandleAndCenter() {
        let start = PlateEllipseGeometry(
            center: ImagePoint(x: 200, y: 150), majorAxisPx: 160, minorAxisPx: 80, angleRadians: 0
        )
        let minorPoint = PlateProposalGeometry.minorHandlePoint(start)
        let grab = PlateProposalGeometry.grabOffsets(geometry: start, grabPoint: minorPoint)
        let wider = PlateProposalGeometry.draggedMinorHandle(
            start: start, dragPoint: ImagePoint(x: 200, y: 210), offsets: grab
        )
        XCTAssertEqual(wider.majorAxisPx, 160, accuracy: 1e-9)
        XCTAssertEqual(wider.minorAxisPx, 120, accuracy: 1e-9)
        XCTAssertEqual(wider.angleRadians, 0, accuracy: 1e-9)

        // Crossing 1:1 on the minor handle swaps axes instead of jumping.
        let crossed = PlateProposalGeometry.draggedMinorHandle(
            start: start, dragPoint: ImagePoint(x: 200, y: 300), offsets: grab
        )
        XCTAssertEqual(crossed.majorAxisPx, 300, accuracy: 1e-9)
        XCTAssertEqual(crossed.minorAxisPx, 160, accuracy: 1e-9)
        XCTAssertEqual(crossed.angleRadians, .pi / 2.0, accuracy: 1e-9)

        let moved = PlateProposalGeometry.draggedCenter(
            start: start, delta: ImagePoint(x: -12, y: 7)
        )
        XCTAssertEqual(moved.center, ImagePoint(x: 188, y: 157))
        XCTAssertEqual(moved.majorAxisPx, 160)
        XCTAssertEqual(moved.minorAxisPx, 80)
        XCTAssertEqual(moved.angleRadians, 0)
    }

    func testProposalReviewPolicyBoundsObliqueAdjustedAndProvenance() throws {
        let circle = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 120, confidence: 0.9,
            perspectiveRatio: 1.0, mode: .auto,
            ellipseMajorAxisPx: 120, ellipseMinorAxisPx: 120, ellipseAngleRadians: 0,
            autoCalibrationAccepted: true, source: .contourEllipse
        )
        let accepted = PlateProposalPolicy.review(
            detection: circle, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false
        )
        XCTAssertTrue(accepted.withinPresentationBounds)
        XCTAssertTrue(accepted.canConfirm)
        XCTAssertEqual(accepted.provenance, .autoDetected)
        XCTAssertFalse(accepted.isOblique)
        XCTAssertFalse(accepted.requiresAdjustment)

        let oblique = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 160, confidence: 0.85,
            perspectiveRatio: 0.55, mode: .assisted,
            ellipseMajorAxisPx: 160, ellipseMinorAxisPx: 88, ellipseAngleRadians: 0.5,
            autoCalibrationAccepted: false, source: .contourEllipse
        )
        let needsConfirm = PlateProposalPolicy.review(
            detection: oblique, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false
        )
        XCTAssertTrue(needsConfirm.isOblique)
        XCTAssertTrue(needsConfirm.requiresAdjustment)
        XCTAssertTrue(needsConfirm.obliqueWarning)
        XCTAssertTrue(needsConfirm.obliqueOverrideEligible)
        XCTAssertFalse(needsConfirm.canConfirm, "override requires explicit confirmation")
        XCTAssertEqual(needsConfirm.provenance, .assisted)
        let confirmed = PlateProposalPolicy.review(
            detection: oblique, frameWidth: 640, frameHeight: 480, obliqueConfirmed: true
        )
        XCTAssertTrue(confirmed.canConfirm)
        XCTAssertFalse(confirmed.obliqueWarning)
        let adjusted = PlateProposalPolicy.review(
            detection: oblique, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false, adjusted: true
        )
        XCTAssertTrue(adjusted.canConfirm)
        XCTAssertFalse(adjusted.obliqueOverrideEligible)
        XCTAssertEqual(adjusted.provenance, .adjusted)
        let fourPoint = PlateProposalPolicy.review(
            detection: oblique, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false,
            adjusted: true, provenance: .fourPoint
        )
        XCTAssertTrue(fourPoint.canConfirm)
        XCTAssertEqual(fourPoint.provenance, .fourPoint)
        // Manual/gradient-circle proposals cannot use the oblique override.
        let manualCircle = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 160, confidence: 0,
            perspectiveRatio: 1.0, mode: .manual,
            ellipseMajorAxisPx: 160, ellipseMinorAxisPx: 160, ellipseAngleRadians: 0,
            autoCalibrationAccepted: false
        )
        let manualReview = PlateProposalPolicy.review(
            detection: manualCircle, frameWidth: 640, frameHeight: 480, obliqueConfirmed: true
        )
        XCTAssertEqual(manualReview.provenance, .manualTap)
        XCTAssertFalse(manualReview.obliqueOverrideEligible)
        XCTAssertFalse(manualReview.canConfirm)
        XCTAssertTrue(PlateProposalPolicy.review(
            detection: manualCircle, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false, adjusted: true
        ).canConfirm)
        let gradient = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 160, confidence: 0.8,
            perspectiveRatio: 0.55, mode: .assisted,
            ellipseMajorAxisPx: 160, ellipseMinorAxisPx: 88, ellipseAngleRadians: 0,
            autoCalibrationAccepted: false, source: .gradientCircle
        )
        let gradientReview = PlateProposalPolicy.review(
            detection: gradient, frameWidth: 640, frameHeight: 480, obliqueConfirmed: true
        )
        XCTAssertFalse(gradientReview.obliqueOverrideEligible)
        XCTAssertFalse(gradientReview.canConfirm)

        // Outside the frame fails closed even when confirmed/adjusted.
        let outside = PlateDetection(
            center: TrackingPoint(x: 620, y: 150), diameterPx: 160, confidence: 0.9,
            perspectiveRatio: 1.0, mode: .manual,
            ellipseMajorAxisPx: 160, ellipseMinorAxisPx: 160, ellipseAngleRadians: 0,
            autoCalibrationAccepted: true
        )
        let outReview = PlateProposalPolicy.review(
            detection: outside, frameWidth: 640, frameHeight: 480, obliqueConfirmed: true, adjusted: true
        )
        XCTAssertFalse(outReview.withinPresentationBounds)
        XCTAssertFalse(outReview.canConfirm)
        XCTAssertEqual(outReview.provenance, .adjusted)
    }

    func testDetectionFromFittedGeometryBoundsAndAcceptance() throws {
        let fit = FittedPlateEllipse(
            center: ImagePoint(x: 200, y: 150), majorAxisPx: 160,
            minorAxisPx: 90, angleRadians: 0.4
        )
        let detection = try XCTUnwrap(PlateProposalPolicy.detection(
            from: fit, frameWidth: 640, frameHeight: 480, provenance: .fourPoint
        ))
        XCTAssertEqual(detection.center.x, 200, accuracy: 1e-9)
        XCTAssertEqual(detection.ellipseMajorAxisPx, 160, accuracy: 1e-9)
        XCTAssertEqual(detection.ellipseMinorAxisPx, 90, accuracy: 1e-9)
        XCTAssertEqual(detection.ellipseAngleRadians, 0.4, accuracy: 1e-9)
        XCTAssertEqual(detection.mode, .manual)
        XCTAssertFalse(detection.autoCalibrationAccepted, "0.5625 ratio is below the 0.68 calibration floor")
        let review = PlateProposalPolicy.review(
            detection: detection, frameWidth: 640, frameHeight: 480,
            obliqueConfirmed: false, provenance: .fourPoint
        )
        XCTAssertTrue(review.isOblique)
        XCTAssertFalse(review.canConfirm)
        XCTAssertEqual(review.provenance, .fourPoint)

        let circular = FittedPlateEllipse(
            center: ImagePoint(x: 200, y: 150), majorAxisPx: 120,
            minorAxisPx: 120, angleRadians: 0
        )
        let circleDet = try XCTUnwrap(PlateProposalPolicy.detection(
            from: circular, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertTrue(circleDet.autoCalibrationAccepted)
        XCTAssertTrue(PlateProposalPolicy.review(
            detection: circleDet, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false
        ).canConfirm)

        XCTAssertNil(PlateProposalPolicy.detection(
            from: FittedPlateEllipse(center: ImagePoint(x: .nan, y: 1), majorAxisPx: 100, minorAxisPx: 50, angleRadians: 0),
            frameWidth: 640, frameHeight: 480
        ))
    }

    func testWithGeometryPromotesGradientCircleAndAppliesAngle() throws {
        let gradient = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 120, confidence: 0.7,
            perspectiveRatio: 1.0, mode: .assisted,
            ellipseMajorAxisPx: 120, ellipseMinorAxisPx: 120, ellipseAngleRadians: 0,
            autoCalibrationAccepted: false, source: .gradientCircle
        )
        XCTAssertNil(gradient.perspectiveModel(), "gradient-circle fallbacks lose perspective before editing")
        let edited = gradient.withGeometry(
            center: TrackingPoint(x: 210, y: 160),
            majorAxisPx: 160,
            minorAxisPx: 80,
            angleRadians: 0.6
        )
        XCTAssertEqual(edited.source, .contourEllipse)
        XCTAssertEqual(edited.mode, .manual)
        XCTAssertEqual(edited.diameterPx, 160)
        XCTAssertEqual(edited.ellipseMajorAxisPx, 160)
        XCTAssertEqual(edited.ellipseMinorAxisPx, 80)
        XCTAssertEqual(edited.ellipseAngleRadians, 0.6, accuracy: 1e-12)
        XCTAssertEqual(edited.perspectiveRatio, 0.5, accuracy: 1e-12)
        XCTAssertNotNil(edited.perspectiveModel())
        XCTAssertFalse(edited.autoCalibrationAccepted, "0.5 ratio is below the 0.68 calibration floor")
    }

    func testFivePointAndDenseRimFitsAndDegenerateAlgebraicRejection() throws {
        // 5 points: angularly spread Apollonius fallback recovers the ellipse.
        let center = (320.0, 220.0)
        let major = 180.0
        let minor = 90.0
        let angle = 30.0 * .pi / 180.0
        let five = (0..<5).map { index -> ImagePoint in
            ellipsePoint(center: center, major: major, minor: minor, angle: angle,
                         t: Double(index) * 2.0 * .pi / 5.0)
        }
        let fiveFit = try XCTUnwrap(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            five, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertEqual(fiveFit.majorAxisPx, major, accuracy: 2.0)
        XCTAssertEqual(fiveFit.minorAxisPx, minor, accuracy: 2.0)
        XCTAssertEqual(fiveFit.center.x, center.0, accuracy: 2.0)
        XCTAssertEqual(fiveFit.center.y, center.1, accuracy: 2.0)
        assertFitsInside(fiveFit, width: 640, height: 480)

        // 32 points around a rim (with tiny deterministic noise) stay accurate.
        let dense = (0..<32).map { index -> ImagePoint in
            let p = ellipsePoint(center: (300, 230), major: 200, minor: 110, angle: 0.35,
                                 t: Double(index) / 32.0 * 2.0 * .pi)
            let jitter = Double((index % 3) - 1) * 0.15
            return ImagePoint(x: p.x + jitter, y: p.y - jitter)
        }
        let denseFit = try XCTUnwrap(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            dense, frameWidth: 640, frameHeight: 480
        ))
        XCTAssertEqual(denseFit.majorAxisPx, 200, accuracy: 3.0)
        XCTAssertEqual(denseFit.minorAxisPx, 110, accuracy: 3.0)
        assertFitsInside(denseFit, width: 640, height: 480)

        // Near-collinear 6-point input must not become a plausible full-frame
        // ellipse via the ratio clamp; the fallback also rejects it.
        let collinear = (0..<6).map { index in
            ImagePoint(x: 80.0 + Double(index) * 80.0, y: 240.0 + Double(index % 2) * 0.4)
        }
        XCTAssertNil(PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            collinear, frameWidth: 640, frameHeight: 480
        ))
    }

    func testClampedDetectionPreservesModeAndKeepsAutoAcceptance() throws {
        let overhang = PlateDetection(
            center: TrackingPoint(x: 630, y: 240), diameterPx: 160, confidence: 0.9,
            perspectiveRatio: 1.0, mode: .assisted,
            ellipseMajorAxisPx: 160, ellipseMinorAxisPx: 160, ellipseAngleRadians: 0,
            autoCalibrationAccepted: true, source: .contourEllipse
        )
        let clamped = try XCTUnwrap(PlateProposalPolicy.clampedDetection(
            overhang, frameWidth: 640, frameHeight: 480
        ))
        let hyp = EllipseHypothesis(
            center: clamped.center, majorRadius: clamped.ellipseMajorAxisPx / 2.0,
            minorRadius: clamped.ellipseMinorAxisPx / 2.0, angleRadians: clamped.ellipseAngleRadians
        )
        XCTAssertTrue(hyp.isWithinFrame(width: 640, height: 480, edgeTolerancePx: 1e-3))
        XCTAssertEqual(clamped.mode, .assisted, "clamping must not rewrite detector provenance")
        XCTAssertEqual(clamped.source, .contourEllipse)
        XCTAssertEqual(clamped.confidence, 0.9, accuracy: 1e-12)
        XCTAssertTrue(clamped.autoCalibrationAccepted)
        let review = PlateProposalPolicy.review(
            detection: clamped, frameWidth: 640, frameHeight: 480, obliqueConfirmed: false
        )
        XCTAssertTrue(review.withinPresentationBounds)
        XCTAssertTrue(review.canConfirm)
        XCTAssertEqual(review.provenance, .assisted)

        // An already-bounded detection is returned unchanged.
        let inside = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 120, confidence: 0.9,
            perspectiveRatio: 1.0, mode: .auto,
            ellipseMajorAxisPx: 120, ellipseMinorAxisPx: 120, ellipseAngleRadians: 0,
            autoCalibrationAccepted: true
        )
        XCTAssertEqual(PlateProposalPolicy.clampedDetection(inside, frameWidth: 640, frameHeight: 480), inside)
    }

    func testObliqueOverrideRejectsNonObliqueLowSupportArc() {
        // Arc detection with acceptable ratio but low support: not accepted,
        // yet not oblique either. It must not be labeled/confirmed as an
        // oblique override; user must adjust or explicitly accept as adjusted.
        let arc = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 160, confidence: 0.7,
            perspectiveRatio: 0.9, mode: .assisted,
            ellipseMajorAxisPx: 160, ellipseMinorAxisPx: 144, ellipseAngleRadians: 0.2,
            autoCalibrationAccepted: false, source: .arcEllipse
        )
        let review = PlateProposalPolicy.review(
            detection: arc, frameWidth: 640, frameHeight: 480, obliqueConfirmed: true
        )
        XCTAssertFalse(review.isOblique)
        XCTAssertTrue(review.requiresAdjustment)
        XCTAssertFalse(review.obliqueOverrideEligible)
        XCTAssertFalse(review.canConfirm)
        XCTAssertTrue(PlateProposalPolicy.review(
            detection: arc, frameWidth: 640, frameHeight: 480,
            obliqueConfirmed: false, adjusted: true
        ).canConfirm)
    }

    func testWithGeometryUsesEightPixelMinimumAndNormalizesAngle() throws {
        let circle = PlateDetection(
            center: TrackingPoint(x: 200, y: 150), diameterPx: 120, confidence: 0.9,
            perspectiveRatio: 1.0, mode: .auto,
            ellipseMajorAxisPx: 120, ellipseMinorAxisPx: 120, ellipseAngleRadians: 0,
            autoCalibrationAccepted: true
        )
        let tiny = circle.withGeometry(
            center: TrackingPoint(x: 200, y: 150), majorAxisPx: 4, minorAxisPx: 2
        )
        XCTAssertEqual(tiny.ellipseMajorAxisPx, 8)
        XCTAssertEqual(tiny.ellipseMinorAxisPx, 8)
        let wrapped = circle.withGeometry(
            center: TrackingPoint(x: 200, y: 150), majorAxisPx: 120, minorAxisPx: 60, angleRadians: .pi
        )
        XCTAssertEqual(wrapped.ellipseAngleRadians, 0, accuracy: 1e-12)
        XCTAssertEqual(wrapped.ellipseMinorAxisPx, 60)
        XCTAssertEqual(wrapped.perspectiveRatio, 0.5, accuracy: 1e-12)
        XCTAssertFalse(wrapped.autoCalibrationAccepted)
    }
}
