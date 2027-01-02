#if os(iOS)
import AVFoundation
import SwiftUI
import OpenJumpCore

/// Thumbnail decoding is independent of the exact frame service. Only a
/// bounded set of low-resolution previews lives for the editing session.
struct AngleTimeline: View {
    let manifest: JumpVideoManifest
    let index: Int
    let marks: [Int]
    let language: AppLanguage
    let select: (Int) -> Void
    @State private var thumbnails: [Int: UIImage] = [:]
    @GestureState private var dragOrigin: Int? = nil
    @State private var zoom: Double = 1
    @GestureState private var pinch: CGFloat = 1
    @Environment(\.openJumpAccent) private var accent

    private var last: Int { max(1, manifest.frames.count - 1) }
    private var samples: Int { TimelineThumbnails.count(for: manifest) }
    private var scale: Double { min(12, max(1, zoom * Double(pinch))) }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let span = width * scale
            let offset = width / 2 - span * Double(index) / Double(last)
            ZStack(alignment: .leading) {
                Color.white.opacity(0.06)
                HStack(spacing: 0) {
                    ForEach(0..<samples, id: \.self) { i in
                        ZStack {
                            Color.white.opacity(i.isMultiple(of: 2) ? 0.1 : 0.16)
                            if let thumb = thumbnails[i] {
                                Image(uiImage: thumb).resizable().scaledToFill()
                            }
                        }
                        .frame(width: span / Double(samples), height: 44)
                        .clipped()
                    }
                }
                .offset(x: offset)
                ForEach(marks, id: \.self) { frame in
                    Capsule().fill(accent).frame(width: 5, height: 38)
                        .offset(x: offset + span * Double(frame) / Double(last) - 2.5)
                }
                Capsule().fill(.white).frame(width: 3, height: 44)
                    .shadow(radius: 2).offset(x: width / 2 - 1.5)
            }
            .frame(width: width, height: 44, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .updating($dragOrigin) { _, state, _ in
                    if state == nil { state = index }
                }
                .onChanged { value in
                    let origin = dragOrigin ?? index
                    select(AngleWorkspace.scrub(from: origin, translation: value.translation.width,
                                                width: width, count: manifest.frames.count, zoom: scale))
                })
            .simultaneousGesture(MagnificationGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { zoom = min(12, max(1, zoom * Double($0))) })
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("jumps.playback.scrub", language: language))
        .accessibilityValue("\(index + 1) / \(manifest.frames.count)")
        .accessibilityAdjustableAction { direction in
            guard !manifest.frames.isEmpty else { return }
            select(min(manifest.frames.count - 1, max(0, index + (direction == .increment ? 1 : -1))))
        }
        .modifier(TimelineThumbnails(manifest: manifest, thumbnails: $thumbnails))
    }
}

/// Decode a bounded strip once per source. Frame editing uses an index axis,
/// while the two comparison tracks use presentation time (including VFR).
struct TimelineThumbnails: ViewModifier {
    let manifest: JumpVideoManifest
    var timeRange: ClosedRange<Double>? = nil
    @Binding var thumbnails: [Int: UIImage]

    static func count(for manifest: JumpVideoManifest) -> Int {
        min(24, manifest.frames.count)
    }

    private struct TaskKey: Equatable {
        let sourceID: UUID
        let timeRange: ClosedRange<Double>?
    }

    func body(content: Content) -> some View {
        content.task(id: TaskKey(sourceID: manifest.sourceID, timeRange: timeRange)) {
            thumbnails = [:]
            guard !manifest.frames.isEmpty else { return }
            // Prioritize initial frames, and debounce detail requests during a pinch.
            let detail = timeRange != nil && timeRange != 0...1
            do { try await Task.sleep(for: .milliseconds(detail ? 350 : 150)) } catch { return }
            guard !Task.isCancelled else { return }
            let count = Self.count(for: manifest)
            let total = manifest.frames.count
            let times: [(index: Int, time: CMTime)] = (0..<count).map { i in
                if let timeRange, count > 1 {
                    let first = manifest.frames[0].ptsUs
                    let span = manifest.frames[total - 1].ptsUs - first
                    let fraction = Double(i) / Double(count - 1)
                    let offset = Double(span) * (timeRange.lowerBound + fraction * (timeRange.upperBound - timeRange.lowerBound))
                    return (i, CMTime(value: first + Int64(offset.rounded()), timescale: 1_000_000))
                }
                let frameIdx = i * (total - 1) / max(1, count - 1)
                return (i, manifest.frames[frameIdx].time)
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: manifest.video.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 144, height: 144)
            let interval = (times[count - 1].time.seconds - times[0].time.seconds) / Double(max(1, count - 1))
            let tolerance = CMTime(seconds: timeRange == nil ? 0.25 : min(0.25, interval / 2), preferredTimescale: 1_000_000)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            let nsValues = times.map { NSValue(time: $0.time) }
            var indexByTime: [Int64: [Int]] = [:]
            for entry in times {
                let key = Int64((CMTimeGetSeconds(entry.time) * 1_000_000).rounded())
                indexByTime[key, default: []].append(entry.index)
            }
            let lookup = indexByTime
            let generatorBox = SendableGeneratorBox(generator)
            let stream = AsyncStream<(Int, CGImage)> { continuation in
                let remaining = LockedCounter(count)
                generatorBox.generator.generateCGImagesAsynchronously(forTimes: nsValues) { requestedTime, image, _, result, _ in
                    if result == .succeeded, let image {
                        let key = Int64((CMTimeGetSeconds(requestedTime) * 1_000_000).rounded())
                        if let indices = lookup[key] {
                            for idx in indices {
                                continuation.yield((idx, image))
                            }
                        }
                    }
                    if remaining.decrement() == 0 {
                        continuation.finish()
                    }
                }
                continuation.onTermination = { _ in
                    generatorBox.generator.cancelAllCGImageGeneration()
                }
            }
            var pending: [Int: UIImage] = [:]
            for await (idx, cgImage) in stream {
                if Task.isCancelled { break }
                pending[idx] = UIImage(cgImage: cgImage)
                if pending.count >= 6 {
                    thumbnails.merge(pending) { _, new in new }
                    pending.removeAll(keepingCapacity: true)
                }
            }
            if !Task.isCancelled && !pending.isEmpty {
                thumbnails.merge(pending) { _, new in new }
            }
        }
    }
}

private final class SendableGeneratorBox: @unchecked Sendable {
    let generator: AVAssetImageGenerator
    init(_ generator: AVAssetImageGenerator) { self.generator = generator }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int
    init(_ value: Int) { self.value = value }
    func decrement() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value -= 1
        return value
    }
}
#endif
