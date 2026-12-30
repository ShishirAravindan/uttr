import Foundation

/// Where the selected speech model is, as Settings shows it.
enum SpeechModelStatus: Equatable {
    /// `retryHint` is set once a dictation was attempted too early.
    case loading(retryHint: Bool)
    case downloading(percent: Int)
    case ready
    case failed(String)

    /// One step of preparation, as the provider reports it.
    enum Step {
        case listingFiles
        case downloading(totalFiles: Int)
        case compiling
    }

    /// The download takes the first half of `fraction`. A cached model also reports
    /// a download, of no files.
    static func during(_ step: Step, fraction: Double) -> SpeechModelStatus {
        switch step {
        case .listingFiles:
            return .downloading(percent: 0)
        case .downloading(let totalFiles) where totalFiles > 0:
            return .downloading(percent: Int((min(max(fraction, 0), 0.5) * 200).rounded(.down)))
        case .downloading, .compiling:
            return .loading(retryHint: false)
        }
    }

    /// Progress only moves a load that is still under way, and keeps the retry hint.
    func updated(with progress: SpeechModelStatus) -> SpeechModelStatus {
        switch (self, progress) {
        case (.ready, _), (.failed, _): return self
        case (.loading(true), .loading): return self
        default: return progress
        }
    }
}
