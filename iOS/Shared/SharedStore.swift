import Foundation

/// The speech models the phone can use.
enum PhoneModel: String, CaseIterable, Identifiable {
    /// Small enough to run inside a keyboard with room to spare.
    case compact = "fluidaudio.parakeet.110m"
    /// The desktop default. Not yet measured inside a keyboard on a 4 GB iPhone.
    case multilingual = "fluidaudio.parakeet.v3"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .compact: return "Parakeet 110M"
        case .multilingual: return "Parakeet v3"
        }
    }

    var note: String {
        switch self {
        case .compact: return "English · 227 MB"
        case .multilingual: return "Multilingual, as on the Mac · 483 MB · may not fit on this iPhone"
        }
    }
}

/// What one dictation cost. The app shows the latest, so the proof of concept answers
/// its own questions on a real phone.
struct DictationReport: Codable {
    var date = Date()
    var model: String
    /// Press to first audio.
    var microphoneSeconds: Double?
    var spokenSeconds: Double
    /// Set only on the dictation that loaded the model.
    var loadSeconds: Double?
    var transcribeSeconds: Double?
    var memoryMB: Int
    /// What iOS would still let the keyboard use.
    var memoryLeftMB: Int
    var error: String?
}

/// Everything the app and the keyboard share, in the App Group. The keyboard can only
/// reach it with Full Access.
enum SharedStore {
    static let group = "group.io.github.Rakk301.uttr"

    static let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    static let defaults = UserDefaults(suiteName: group) ?? .standard

    /// Falls back to the process's own storage, so an unsigned build still runs.
    private static var root: URL {
        container ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var modelsDirectory: URL { root.appendingPathComponent("Models", isDirectory: true) }
    static var historyFile: URL { root.appendingPathComponent("History/transcription_history.json") }

    static func makeHistory() -> HistoryManager {
        HistoryManager(historyFileURL: historyFile)
    }

    static var model: PhoneModel {
        get { defaults.string(forKey: "model").flatMap(PhoneModel.init) ?? .compact }
        set { defaults.set(newValue.rawValue, forKey: "model") }
    }

    /// Set once every file has arrived, so a partial download is never loaded.
    static func isDownloaded(_ model: PhoneModel) -> Bool {
        defaults.bool(forKey: "downloaded.\(model.rawValue)")
    }

    static func setDownloaded(_ model: PhoneModel, _ value: Bool) {
        defaults.set(value, forKey: "downloaded.\(model.rawValue)")
    }

    /// When the keyboard last ran with Full Access. Only the keyboard can know.
    static var keyboardSeen: Date? {
        get { defaults.object(forKey: "keyboardSeen") as? Date }
        set { defaults.set(newValue, forKey: "keyboardSeen") }
    }

    static var report: DictationReport? {
        get { defaults.data(forKey: "report").flatMap { try? JSONDecoder().decode(DictationReport.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "report") }
    }

    // MARK: - Memory limit

    /// iOS ends a keyboard that uses too much memory, without telling it. Work that never
    /// finished leaves this count behind, and the next keyboard stops trying by itself.
    static var unfinishedWork: Int {
        get { defaults.integer(forKey: "unfinishedWork") }
        set { defaults.set(newValue, forKey: "unfinishedWork") }
    }
}
