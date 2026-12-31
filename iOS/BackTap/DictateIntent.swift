import ActivityKit
import AppIntents

/// The one action: the first run starts recording, the next one stops and writes.
/// Back Tap, AssistiveTouch and Siri reach it through Shortcuts, Control Center directly.
///
/// `AudioRecordingIntent` is Apple's way to record without opening the app, and requires
/// a Live Activity for as long as the microphone is open. `LiveActivityIntent` makes iOS
/// run it in the app's process instead of the widget's.
struct DictateIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Dictate"
    static let description = IntentDescription("Starts recording. Run it again to stop and copy the text.")

    /// Set by the app as it launches, including when iOS launches it in the background.
    @MainActor static var toggle: (() async throws -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let toggle = Self.toggle else {
            AttemptLog.begin("iOS ran this in \(ProcessInfo.processInfo.processName), not in the app")
            AttemptLog.end("Failed: wrong process")
            throw DictateError.wrongProcess
        }
        try await toggle()
        return .result()
    }
}

enum DictateError: Error, CustomLocalizedStringResourceConvertible {
    case wrongProcess, noPermission, busy, refused

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .wrongProcess: return "iOS didn’t start uttr. Open it once and try again"
        case .noPermission: return "Open uttr to allow the microphone"
        case .busy: return "uttr is still writing the last one"
        case .refused: return "iOS didn’t let uttr open the microphone"
        }
    }
}

struct DictationActivity: ActivityAttributes {
    enum Phase: String, Codable { case listening, transcribing, delivered, failed }

    struct ContentState: Codable, Hashable {
        var phase: Phase
        var startedAt: Date
    }
}
