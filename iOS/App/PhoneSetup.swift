import AVFAudio
import SwiftUI
import UIKit

/// What still stands between a fresh install and the keyboard working.
@MainActor
final class PhoneSetup: ObservableObject {
    @Published private(set) var microphone = AVAudioApplication.shared.recordPermission
    @Published private(set) var isKeyboardAdded = false
    @Published private(set) var hasFullAccess = false
    @Published private(set) var choice = SharedStore.model
    @Published private(set) var modelStatus: SpeechModelStatus?
    @Published private(set) var report = SharedStore.report
    @Published private(set) var history = SharedStore.makeHistory()
    @Published private(set) var attempts = AttemptLog.attempts

    private var download: Task<Void, Never>?

    var isModelReady: Bool { modelStatus == .ready }
    var isDone: Bool { microphone == .granted && isModelReady && isKeyboardAdded && hasFullAccess }

    init() { refresh() }

    /// The keyboard and Settings change these while the app is away.
    func refresh() {
        microphone = AVAudioApplication.shared.recordPermission
        let keyboards = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") ?? []
        let keyboardID = (Bundle.main.bundleIdentifier ?? "") + ".keyboard"
        isKeyboardAdded = keyboards.contains(keyboardID)
        hasFullAccess = isKeyboardAdded && SharedStore.keyboardSeen != nil
        report = SharedStore.report
        history = SharedStore.makeHistory()
        attempts = AttemptLog.attempts
        if download == nil { modelStatus = SharedStore.isDownloaded(choice) ? .ready : failure }
    }

    private var failure: SpeechModelStatus? {
        if case .failed = modelStatus { return modelStatus }
        return nil
    }

    func allowMicrophone() {
        guard microphone == .undetermined else { return openSettings() }
        Task {
            _ = await AVAudioApplication.requestRecordPermission()
            refresh()
        }
    }

    func openSettings() {
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
    }

    func choose(_ model: PhoneModel) {
        guard model != choice, download == nil else { return }
        choice = model
        SharedStore.model = model
        SharedStore.unfinishedWork = 0
        modelStatus = nil
        refresh()
    }

    func downloadModel() {
        guard download == nil else { return }
        modelStatus = .downloading(percent: 0)
        // iOS suspends the download if the phone locks.
        UIApplication.shared.isIdleTimerDisabled = true
        download = Task {
            var result = SpeechModelStatus.ready
            do {
                try await PhoneSpeechModel.download(choice) { [weak self] in self?.modelStatus = $0 }
            } catch {
                result = .failed(error.localizedDescription)
            }
            UIApplication.shared.isIdleTimerDisabled = false
            download = nil
            // Progress reported just before the end is still queued on the main queue.
            DispatchQueue.main.async { self.modelStatus = result }
        }
    }

    func clearHistory() {
        history.clearHistory()
    }
}
