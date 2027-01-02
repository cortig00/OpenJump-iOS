import Foundation
import OpenJumpCore

struct VideoReviewReadout {
    private let index: Int?
    private let count: Int

    init(ptsUs: Int64, times: [Int64]) {
        index = FrameNavigation.nearestIndex(ptsUs: ptsUs, frameTimesUs: times)
        count = times.count
    }

    var frameLabel: String? { index.map { "F \($0 + 1) / \(count)" } }

    func canStep(_ delta: Int) -> Bool {
        guard let index else { return false }
        return delta < 0 ? index > 0 : delta > 0 && index < count - 1
    }

    static func clock(_ ptsUs: Int64, locale: Locale) -> String {
        let clamped = max(ptsUs, 0)
        let ticks = clamped / 10_000 + (clamped % 10_000 >= 5_000 ? 1 : 0)
        let separator = locale.decimalSeparator ?? "."
        return String(format: "%lld:%02lld%@%02lld", ticks / 6000, ticks / 100 % 60, separator, ticks % 100)
    }
}
