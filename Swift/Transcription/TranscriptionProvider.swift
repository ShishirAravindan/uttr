import Foundation

protocol TranscriptionProvider: AnyObject {
    /// Stable identifier used in settings persistence, e.g. "fluidaudio.parakeet.v3"
    var id: String { get }
    /// Human-readable name shown in the UI, e.g. "Parakeet v3 (multilingual)"
    var displayName: String { get }
    /// The model's name without its language note, e.g. "Parakeet v3"
    var shortName: String { get }
    /// Whether the model files are already on this Mac.
    var isDownloaded: Bool { get }
    /// Where the model files are kept, downloaded or not.
    var modelDirectory: URL { get }
    /// Called at app launch, on provider change, and to retry a failed load. Idempotent.
    /// `onProgress` reports arrive in order.
    func prepare(onProgress: @escaping @MainActor (SpeechModelStatus) -> Void) async throws
    /// Transcribe a WAV file at the recorder's native sample rate.
    func transcribe(audioFileURL: URL) async throws -> String
    /// Called when switching away from this provider. Releases models/processes.
    func teardown() async
}

enum TranscriptionProviderFactory {
    static func make(id: String) -> TranscriptionProvider {
        switch id {
        case "fluidaudio.parakeet.v2":
            return FluidAudioProvider(version: .v2)
        default:
            return FluidAudioProvider(version: .v3)
        }
    }
}
