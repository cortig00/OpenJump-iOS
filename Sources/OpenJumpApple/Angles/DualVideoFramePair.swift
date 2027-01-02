#if os(iOS)
import OpenJumpCore

/// Commit both images as one SwiftUI value. Never promote a relaxed-tolerance
/// preview to a measured frame, even when its requested PTS matches.
struct DualVideoFramePair {
    struct Failure: Error {
        let slot: DualVideoNavigation.Slot
    }

    var a: PresentedJumpFrame?
    var b: PresentedJumpFrame?

    func isExact(_ nav: DualVideoNavigation, a: JumpVideoManifest?, b: JumpVideoManifest?) -> Bool {
        (a != nil || b != nil)
            && Self.matches(self.a, a, nav.indexA)
            && Self.matches(self.b, b, nav.indexB)
    }

    private static func matches(_ frame: PresentedJumpFrame?, _ source: JumpVideoManifest?, _ index: Int) -> Bool {
        guard let source else { return frame == nil }
        guard let frame, !frame.isPreview, source.frames.indices.contains(index) else { return false }
        return frame.sourceID == source.sourceID && frame.index == index && frame.ptsUs == source.frames[index].ptsUs
    }

    func loading(
        _ nav: DualVideoNavigation, a: JumpVideoManifest?, b: JumpVideoManifest?,
        serviceA: JumpVideoService, serviceB: JumpVideoService, preview: Bool
    ) async throws -> Self {
        async let left = Self.load(.a, self.a, a, nav.indexA, serviceA, preview)
        async let right = Self.load(.b, self.b, b, nav.indexB, serviceB, preview)
        return try await Self(a: left, b: right)
    }

    private static func load(
        _ slot: DualVideoNavigation.Slot, _ current: PresentedJumpFrame?, _ source: JumpVideoManifest?,
        _ index: Int, _ service: JumpVideoService, _ preview: Bool
    ) async throws -> PresentedJumpFrame? {
        guard let source else { return nil }
        if matches(current, source, index) { return current }
        do {
            try Task.checkCancellation()
            if preview { return try await service.previewFrame(manifest: source, index: index) }
            return try await service.frame(manifest: source, index: index)
        } catch {
            try Task.checkCancellation()
            throw Failure(slot: slot)
        }
    }
}
#endif
