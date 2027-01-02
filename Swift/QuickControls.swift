import Foundation

/// The decisions behind Quick Controls, kept apart from its view.
enum QuickControls {
    private static let speedStep = 0.25

    /// The next multiple of 0.25 in that direction, or `nil` at the limit.
    static func playbackRate(after rate: Double, faster: Bool, in range: ClosedRange<Double>) -> Double? {
        // Settings steps by 0.05, which drifts, so compare at the precision shown.
        let rate = (rate * 100).rounded() / 100
        guard faster ? rate < range.upperBound : rate > range.lowerBound else { return nil }
        let steps = rate / speedStep
        let next = (faster ? steps.rounded(.down) + 1 : steps.rounded(.up) - 1) * speedStep
        return min(max(next, range.lowerBound), range.upperBound)
    }

    /// The newest dictated or instructed text. Read Aloud entries are not results.
    static func lastResult(in entries: [TranscriptionEntry]) -> TranscriptionEntry? {
        entries.first { $0.kind != .readAloud }
    }

    static func age(of date: Date, now: Date) -> String {
        let minutes = Int(max(now.timeIntervalSince(date), 0) / 60)
        switch minutes {
        case 0: return "just now"
        case ..<60: return "\(minutes) min ago"
        case ..<1440: return "\(minutes / 60) hr ago"
        case ..<2880: return "1 day ago"
        default: return "\(minutes / 1440) days ago"
        }
    }
}
