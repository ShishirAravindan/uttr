enum SpeechCompletion: Equatable, Sendable {
    case finished
    case failed(String)
}

/// Which part of the text a sectioned voice is on, counting from 1.
struct SpeechSection: Equatable {
    let number: Int
    let count: Int
}

struct SpeechStatus: Equatable {
    var isBuffering: Bool
    /// `nil` for a voice that doesn't read in sections.
    var section: SpeechSection? = nil

    var canSkip: Bool { section.map { $0.number < $0.count } ?? false }
}
