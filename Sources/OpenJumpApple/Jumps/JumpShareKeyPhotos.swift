#if os(iOS)
import AVFoundation
import OpenJumpCore
import SwiftUI
import UIKit

struct JumpKeyFramePhoto: Identifiable {
    let mark: JumpEventMark
    let image: UIImage
    var id: JumpEventKind { mark.kind }
}

/// Loads exact takeoff/landing frame thumbnails from the jump video for the
/// share card and the Jump Result key-frames strip. Failures are best-effort:
/// any missing frame simply omits that photo.
enum JumpShareKeyPhotoLoader {
    private enum PhotoError: Error { case unavailable }

    static func loadEventPhotos(
        videoURL: URL,
        events: [JumpEventMark],
        maximumPixelDimension: CGFloat = 480
    ) async -> [JumpKeyFramePhoto] {
        var seen = Set<JumpEventKind>()
        let marks = events
            .sorted { $0.ptsUs < $1.ptsUs }
            .filter { seen.insert($0.kind).inserted }
        guard !marks.isEmpty, !Task.isCancelled else { return [] }

        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumPixelDimension, height: maximumPixelDimension)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var photos: [JumpKeyFramePhoto] = []
        for mark in marks {
            guard !Task.isCancelled,
                  let requestUs = FrameTimeMatching.keyPhotoRequestUs(forMarkUs: mark.ptsUs) else { break }
            let time = CMTime(value: requestUs, timescale: 1_000_000)
            do {
                let (image, actualTime): (CGImage, CMTime) = try await CallbackDeadline.run(
                    timeout: .seconds(10), cancel: { generator.cancelAllCGImageGeneration() }
                ) { complete in
                    generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, actualTime, result, error in
                        switch result {
                        case .succeeded:
                            guard let image else {
                                complete(.failure(error ?? PhotoError.unavailable))
                                return
                            }
                            complete(.success((image, actualTime)))
                        case .failed, .cancelled:
                            complete(.failure(error ?? PhotoError.unavailable))
                        @unknown default:
                            complete(.failure(PhotoError.unavailable))
                        }
                    }
                }
                let actualUs = try? MediaProbe.microseconds(for: actualTime)
                guard !Task.isCancelled,
                      let actualUs,
                      FrameTimeMatching.matches(actualUs: actualUs, requestedUs: mark.ptsUs) else { continue }
                photos.append(JumpKeyFramePhoto(mark: mark, image: UIImage(cgImage: image)))
            } catch {
                continue
            }
        }
        return photos
    }

    /// Loads at most two 720 px key photos. Each exact-PTS request has a 10 s
    /// deadline and is cancelled with the calling `.task` (sheet dismissed /
    /// source changed) so a slow AVAssetImageGenerator never lingers. Any
    /// timeout, cancellation, decode failure or non-exact actual time simply
    /// omits that photo (best-effort text-only fallback preserved).
    static func load(
        videoURL: URL,
        events: [JumpEventMark],
        maximumPixelDimension: CGFloat = 1440
    ) async -> [ShareCardKeyPhoto] {
        let takeoff = events.first { $0.kind == .takeoff }
        let landing = events.first { $0.kind == .landing }
        let marks = [takeoff, landing].compactMap { $0 }
        guard !marks.isEmpty, !Task.isCancelled else { return [] }

        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumPixelDimension, height: maximumPixelDimension)
        // Canonical marks are rounded µs (within 0.5 µs of the native frame
        // PTS). AVAssetImageGenerator selects the frame covering the requested
        // time (at-or-before): a mark rounded DOWN sits <1 µs inside the
        // previous frame's interval. On iPhone XR / iOS 16.0.2, requesting
        // 683333 µs with ±1 ms tolerance still returned the previous frame
        // (actual 10240/15360 = 666667 µs), which the actual-time guard then
        // rejected. Request mark + 1 µs with zero tolerance so the request
        // lands inside the intended frame's interval; keep the ±1 ms
        // actual-time guard against the canonical mark so an adjacent frame
        // can never be accepted.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        var photos: [ShareCardKeyPhoto] = []
        for mark in marks {
            guard !Task.isCancelled,
                  let requestUs = FrameTimeMatching.keyPhotoRequestUs(forMarkUs: mark.ptsUs) else { break }
            let time = CMTime(value: requestUs, timescale: 1_000_000)
            do {
                let (image, actualTime): (CGImage, CMTime) = try await CallbackDeadline.run(
                    timeout: .seconds(10), cancel: { generator.cancelAllCGImageGeneration() }
                ) { complete in
                    generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, actualTime, result, error in
                        switch result {
                        case .succeeded:
                            guard let image else {
                                complete(.failure(error ?? PhotoError.unavailable))
                                return
                            }
                            complete(.success((image, actualTime)))
                        case .failed, .cancelled:
                            complete(.failure(error ?? PhotoError.unavailable))
                        @unknown default:
                            complete(.failure(PhotoError.unavailable))
                        }
                    }
                }
                // Actual time is the native frame CMTime (e.g. 10/600 or
                // 50/600), rounded by MediaProbe to the same µs the mark came
                // from; accept within the 1 ms tolerance against the canonical
                // mark. An adjacent frame (≥1/240 s away) is always rejected.
                let actualUs = try? MediaProbe.microseconds(for: actualTime)
                guard !Task.isCancelled,
                      let actualUs,
                      FrameTimeMatching.matches(actualUs: actualUs, requestedUs: mark.ptsUs) else { continue }
                let role: ShareCardKeyPhoto.Role = mark.kind == .takeoff ? .takeoff : .landing
                photos.append(ShareCardKeyPhoto(
                    role: role,
                    image: UIImage(cgImage: image),
                    ptsUs: mark.ptsUs
                ))
            } catch {
                // Best-effort: omit the photo on timeout/cancel/decode error.
                continue
            }
        }
        return photos
    }
}

/// Wrapper around `ShareCardSheet` that asynchronously attaches exact
/// takeoff/landing frame photos from the current jump video before rendering.
struct JumpShareCardSheet: View {
    let content: ShareCardContent
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    let colorblindMode: Bool
    let videoContext: VideoExportContext?
    let initialMode: VideoExportMode
    let videoURL: URL?
    let events: [JumpEventMark]

    @State private var keyPhotos: [ShareCardKeyPhoto] = []

    private var loadKey: String {
        let urlKey = videoURL?.absoluteString ?? ""
        let marks = events.map { "\($0.kind.rawValue):\($0.ptsUs)" }.joined(separator: ",")
        return "\(urlKey)|\(marks)"
    }

    var body: some View {
        ShareCardSheet(
            content: content.withKeyPhotos(keyPhotos),
            language: language,
            units: units,
            locale: locale,
            colorblindMode: colorblindMode,
            videoContext: videoContext,
            initialMode: initialMode
        )
        .task(id: loadKey) {
            // Drop any previous video's photos immediately so a reload never
            // shows stale thumbnails while the new frames extract.
            keyPhotos = []
            guard let videoURL else { return }
            keyPhotos = await JumpShareKeyPhotoLoader.load(videoURL: videoURL, events: events)
        }
    }
}
#endif
