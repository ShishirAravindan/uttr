import Foundation

/// One press, step by step. Every step is saved as it happens, so an attempt that iOS
/// ends partway still shows how far it got.
struct Attempt: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var steps: [String] = []
    var outcome: String?

    var summary: String { outcome ?? "Not finished" }

    var text: String {
        "\(date.formatted(date: .abbreviated, time: .standard)): \(summary)\n" + steps.map { "  \($0)" }.joined(separator: "\n")
    }
}

enum AttemptLog {
    private static let defaults = UserDefaults(suiteName: "group.io.github.Rakk301.uttr") ?? .standard
    private static let key = "backTapAttempts"

    /// Newest first.
    static var attempts: [Attempt] {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Attempt].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(Array(newValue.prefix(12))), forKey: key) }
    }

    static func begin(_ step: String) {
        attempts.insert(Attempt(steps: [step]), at: 0)
    }

    static func note(_ step: String) {
        guard !attempts.isEmpty else { return }
        attempts[0].steps.append(step)
    }

    static func end(_ outcome: String) {
        guard !attempts.isEmpty else { return }
        attempts[0].outcome = outcome
    }
}
