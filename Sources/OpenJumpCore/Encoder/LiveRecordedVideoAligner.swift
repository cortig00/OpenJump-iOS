import Foundation

public struct AlignedLiveVideoData: Equatable, Sendable {
    public let calibration: MetricCalibration
    public let observations: [TrackingObservation]
    public let sourceOrdinals: [Int]

    public init(calibration: MetricCalibration, observations: [TrackingObservation], sourceOrdinals: [Int] = []) {
        self.calibration = calibration
        self.observations = observations
        self.sourceOrdinals = sourceOrdinals
    }
}

/// Pure-Swift alignment between Live Encoder camera analysis coordinates/timestamps
/// and a concurrently recorded MP4 file (port of Android v1.6 `LiveRecordedVideoAligner.kt`).
public enum LiveRecordedVideoAligner {
    private static let minAlignedSamples = 5
    private static let preStartGraceUs: Int64 = 8_000

    public static func align(
        calibration: MetricCalibration,
        observations: [TrackingObservation],
        trackingWidth: Int,
        trackingHeight: Int,
        videoIndex: VideoFrameIndex,
        recordingStartSensorTsUs: Int64? = nil
    ) -> AlignedLiveVideoData? {
        guard trackingWidth > 0, trackingHeight > 0,
              observations.count >= minAlignedSamples,
              videoIndex.frameTimesUs.count >= minAlignedSamples else { return nil }

        let swapped = videoIndex.rotationDegrees == 90 || videoIndex.rotationDegrees == 270
        let presW = swapped ? videoIndex.height : videoIndex.width
        let presH = swapped ? videoIndex.width : videoIndex.height
        guard presW > 0, presH > 0 else { return nil }

        let scaleX = Double(presW) / Double(trackingWidth)
        let scaleY = Double(presH) / Double(trackingHeight)
        guard scaleX.isFinite, scaleX > 0.0, scaleY.isFinite, scaleY > 0.0 else { return nil }

        let scaledA = clampImagePoint(calibration.pointA, scaleX: scaleX, scaleY: scaleY, width: presW, height: presH)
        let scaledB = clampImagePoint(calibration.pointB, scaleX: scaleX, scaleY: scaleY, width: presW, height: presH)
        let scaledPerspective = calibration.perspective.flatMap { try? $0.scaled(scaleX: scaleX, scaleY: scaleY) }

        let scaledMetersPerPixel: Double
        if let scaledPerspective {
            scaledMetersPerPixel = calibration.referenceLengthM / scaledPerspective.effectiveVerticalDiameterPx
        } else {
            let oldSpan = hypot(calibration.pointB.x - calibration.pointA.x, calibration.pointB.y - calibration.pointA.y)
            let newSpan = hypot(scaledB.x - scaledA.x, scaledB.y - scaledA.y)
            if oldSpan > 1e-6 && newSpan > 1e-6 {
                scaledMetersPerPixel = calibration.metersPerPixel * (oldSpan / newSpan)
            } else {
                scaledMetersPerPixel = calibration.metersPerPixel / scaleY
            }
        }
        guard scaledMetersPerPixel.isFinite, scaledMetersPerPixel > 0.0 else { return nil }

        let frameTimesUs = videoIndex.frameTimesUs
        let firstMp4PtsUs = frameTimesUs[0]
        let startOffset: Int
        if let recordingStartSensorTsUs {
            if let idx = observations.firstIndex(where: { $0.timestampUs >= recordingStartSensorTsUs - preStartGraceUs }),
               observations.count - idx >= minAlignedSamples {
                startOffset = idx
            } else {
                startOffset = 0
            }
        } else {
            startOffset = 0
        }

        let anchorSensorUs: Int64
        if let recordingStartSensorTsUs, observations[startOffset].timestampUs >= recordingStartSensorTsUs {
            anchorSensorUs = recordingStartSensorTsUs
        } else {
            anchorSensorUs = observations[startOffset].timestampUs
        }

        var alignedObs: [TrackingObservation] = []
        alignedObs.reserveCapacity(observations.count - startOffset)
        var sourceOrdinals: [Int] = []
        sourceOrdinals.reserveCapacity(observations.count - startOffset)
        var prevFrameIndex = -1
        var prevErrorUs: Int64 = .max
        var firstMappedFrameIndex: Int?

        for i in startOffset..<observations.count {
            let obs = observations[i]
            let sensorDeltaUs = max(obs.timestampUs - anchorSensorUs, 0)
            let targetPtsUs = firstMp4PtsUs + sensorDeltaUs
            let mappedFrameIndex = nearestFrameIndex(frameTimesUs: frameTimesUs, targetPtsUs: targetPtsUs)
            let errorUs = abs(targetPtsUs - frameTimesUs[mappedFrameIndex])
            if mappedFrameIndex < prevFrameIndex {
                continue
            }
            if mappedFrameIndex == prevFrameIndex {
                if errorUs < prevErrorUs, !alignedObs.isEmpty {
                    let canonicalPtsUs = frameTimesUs[mappedFrameIndex]
                    let scaledPoint = obs.point.map { pt in
                        TrackingPoint(
                            x: min(max(pt.x * scaleX, 0.0), Double(max(presW - 1, 0))),
                            y: min(max(pt.y * scaleY, 0.0), Double(max(presH - 1, 0)))
                        )
                    }
                    alignedObs[alignedObs.count - 1] = TrackingObservation(
                        timestampUs: canonicalPtsUs,
                        point: scaledPoint,
                        confidence: obs.confidence,
                        status: obs.status,
                        kind: obs.kind,
                        frameIndex: mappedFrameIndex
                    )
                    sourceOrdinals[sourceOrdinals.count - 1] = i
                    prevErrorUs = errorUs
                }
                continue
            }
            prevFrameIndex = mappedFrameIndex
            prevErrorUs = errorUs
            if firstMappedFrameIndex == nil {
                firstMappedFrameIndex = mappedFrameIndex
            }
            let canonicalPtsUs = frameTimesUs[mappedFrameIndex]
            let scaledPoint = obs.point.map { pt in
                TrackingPoint(
                    x: min(max(pt.x * scaleX, 0.0), Double(max(presW - 1, 0))),
                    y: min(max(pt.y * scaleY, 0.0), Double(max(presH - 1, 0)))
                )
            }
            alignedObs.append(TrackingObservation(
                timestampUs: canonicalPtsUs,
                point: scaledPoint,
                confidence: obs.confidence,
                status: obs.status,
                kind: obs.kind,
                frameIndex: mappedFrameIndex
            ))
            sourceOrdinals.append(i)
        }

        guard alignedObs.count >= minAlignedSamples,
              alignedObs.contains(where: { $0.point != nil }),
              let frameIndex = firstMappedFrameIndex,
              let alignedCalibration = try? MetricCalibration(
                  frameIndex: frameIndex,
                  pointA: scaledA,
                  pointB: scaledB,
                  referenceLengthM: calibration.referenceLengthM,
                  metersPerPixel: scaledMetersPerPixel,
                  perspective: scaledPerspective
              ) else { return nil }

        return AlignedLiveVideoData(calibration: alignedCalibration, observations: alignedObs, sourceOrdinals: sourceOrdinals)
    }

    private static func clampImagePoint(
        _ point: ImagePoint,
        scaleX: Double,
        scaleY: Double,
        width: Int,
        height: Int
    ) -> ImagePoint {
        ImagePoint(
            x: min(max(point.x * scaleX, 0.0), Double(max(width - 1, 0))),
            y: min(max(point.y * scaleY, 0.0), Double(max(height - 1, 0)))
        )
    }

    private static func nearestFrameIndex(frameTimesUs: [Int64], targetPtsUs: Int64) -> Int {
        let last = frameTimesUs.count - 1
        if targetPtsUs <= frameTimesUs[0] { return 0 }
        if targetPtsUs >= frameTimesUs[last] { return last }
        var low = 0
        var high = last
        while low <= high {
            let mid = (low + high) >> 1
            let midVal = frameTimesUs[mid]
            if midVal < targetPtsUs {
                low = mid + 1
            } else if midVal > targetPtsUs {
                high = mid - 1
            } else {
                return mid
            }
        }
        let prev = min(max(high, 0), last)
        let next = min(max(low, 0), last)
        return abs(targetPtsUs - frameTimesUs[prev]) <= abs(frameTimesUs[next] - targetPtsUs) ? prev : next
    }
}
