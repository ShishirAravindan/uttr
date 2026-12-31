import ActivityKit
import AVFAudio
import AudioToolbox
import UIKit

/// Press, speak, press, without uttr on screen: records in the app's own process, writes
/// with the on-device model and copies the text.
///
/// Apple doesn't document when iOS allows the microphone to open for an app in the
/// background, and reports disagree. So a press tries each recipe in turn and logs what
/// iOS answered. Once a real phone has settled it, only the one that works should stay.
@MainActor
final class BackgroundDictation {
    static let shared = BackgroundDictation()

    private struct Recipe {
        let name: String
        let options: AVAudioSession.CategoryOptions
        let activityFirst: Bool
    }

    // No Bluetooth microphones in the options, so the iPhone's own is used even with AirPods in.
    private static let recipes = [
        Recipe(name: "Shares audio, session first", options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker], activityFirst: false),
        Recipe(name: "Takes audio, session first", options: [.allowBluetoothA2DP, .defaultToSpeaker], activityFirst: false),
        Recipe(name: "Shares audio, Live Activity first", options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker], activityFirst: true)
    ]

    private let session = AVAudioSession.sharedInstance()
    private var speech: PhoneSpeechModel?
    private var activity: Activity<DictationActivity>?
    private var capture: Capture?
    private var isBusy = false
    private var limit: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private init() {
        // A call or a lost microphone ends the recording, and keeps the words so far.
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let capture = self.capture, !capture.isRunning else { return }
                    AttemptLog.note("iOS stopped the recording")
                    await self.finish()
                }
            })
        }
    }

    func toggle() async throws {
        guard !isBusy else { throw DictateError.busy }
        if capture == nil { try await start() } else { await finish() }
    }

    // MARK: - Start

    private func start() async throws {
        isBusy = true
        defer { isBusy = false }
        let pressed = Date()
        AttemptLog.begin("\(Self.appState), launched \(Self.seconds(Self.processAge)) before the press, iOS \(UIDevice.current.systemVersion)")
        guard AVAudioApplication.shared.recordPermission == .granted else {
            AttemptLog.end("Failed: no microphone permission")
            throw DictateError.noPermission
        }
        // Left behind if iOS ended uttr while it was recording.
        for old in Activity<DictationActivity>.activities { await old.end(nil, dismissalPolicy: .immediate) }

        for recipe in Self.recipes {
            do {
                let capture = try await open(recipe, pressed: pressed)
                self.capture = capture
                let microphone = session.currentRoute.inputs.first?.portName ?? "unknown"
                AttemptLog.note("\(recipe.name): recording after \(Self.seconds(Date().timeIntervalSince(pressed))), microphone “\(microphone)”")
                AudioServicesPlaySystemSound(1519) // One tap of the haptic engine.
                loadModel()
                limit = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(PCM.longest))
                    if !Task.isCancelled { await self?.finish() }
                }
                return
            } catch {
                AttemptLog.note("\(recipe.name): \(Self.describe(error))")
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        AttemptLog.end("Failed: iOS refused the microphone")
        endActivity(.failed)
        throw DictateError.refused
    }

    private func open(_ recipe: Recipe, pressed: Date) async throws -> Capture {
        if recipe.activityFirst { try showActivity(pressed) }
        try Self.step("audio category") { try session.setCategory(.playAndRecord, mode: .default, options: recipe.options) }
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try Self.step("audio session") { try session.setActive(true) }
        try showActivity(pressed)
        let capture = Capture()
        try Self.step("recorder") { try capture.start() }
        // iOS can accept all of that and still send nothing.
        for _ in 0..<30 where !capture.hasAudio { try await Task.sleep(for: .milliseconds(50)) }
        guard capture.hasAudio else {
            _ = capture.stop()
            throw StepError(step: "recorder", error: CaptureError.silent)
        }
        return capture
    }

    private func showActivity(_ pressed: Date) throws {
        guard activity == nil else { return }
        activity = try Self.step("Live Activity") {
            try Activity.request(attributes: DictationActivity(),
                                 content: .init(state: .init(phase: .listening, startedAt: pressed), staleDate: nil))
        }
    }

    /// Speaking doesn't wait for the model, as on the Mac.
    private func loadModel() {
        let choice = SharedStore.model
        if speech?.choice != choice { speech = PhoneSpeechModel(choice) }
        guard let speech, SharedStore.isDownloaded(choice) else { return }
        Task { try? await speech.prepare() }
    }

    // MARK: - Finish

    private func finish() async {
        guard let capture, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        self.capture = nil
        limit?.cancel()
        let background = UIApplication.shared.beginBackgroundTask()
        let pcm = capture.stop()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        AudioServicesPlaySystemSound(1519)
        AttemptLog.note("Second press: \(Self.appState), \(Self.seconds(PCM.seconds(pcm))) recorded, loudest \(String(format: "%.3f", PCM.peak(pcm)))")
        await show(.transcribing)

        var phase = DictationActivity.Phase.failed
        do {
            guard PCM.peak(pcm) >= PCM.quietest else { throw CaptureError.silent }
            guard let speech, SharedStore.isDownloaded(speech.choice) else { throw PhoneSpeechModelError.notDownloaded }
            try await speech.prepare()
            let text = try await speech.transcribe(pcm).trimmingCharacters(in: .whitespacesAndNewlines)
            AttemptLog.note("Written in \(Self.seconds(speech.transcribeSeconds ?? 0)), model loaded in \(Self.seconds(speech.loadSeconds ?? 0)), \(ProcessMemory.usedMB) MB")
            guard !text.isEmpty else { throw CaptureError.noWords }
            SharedStore.makeHistory().add(text, kind: .dictation)
            let before = UIPasteboard.general.changeCount
            UIPasteboard.general.string = text
            let isCopied = UIPasteboard.general.changeCount != before
            AttemptLog.end(isCopied ? "Worked: text is on the clipboard" : "Recorded and written, but iOS refused the clipboard")
            phase = .delivered
        } catch {
            AttemptLog.end("Recorded, not written: \(Self.describe(error))")
        }
        await show(phase)
        endActivity(phase, releasing: background)
    }

    private func show(_ phase: DictationActivity.Phase) async {
        guard let activity else { return }
        await activity.update(.init(state: .init(phase: phase, startedAt: activity.content.state.startedAt), staleDate: nil))
    }

    /// Outlives the intent by a moment: iOS 27 reportedly ends an app whose recording intent
    /// returns with no Live Activity running.
    private func endActivity(_ phase: DictationActivity.Phase, releasing background: UIBackgroundTaskIdentifier = .invalid) {
        let ending = activity
        activity = nil
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await ending?.end(nil, dismissalPolicy: .immediate)
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    // MARK: - What the log says

    private struct StepError: Error { let step: String; let error: Error }

    private static func step<T>(_ name: String, _ work: () throws -> T) throws -> T {
        do { return try work() } catch { throw StepError(step: name, error: error) }
    }

    private static func describe(_ error: Error) -> String {
        if let failed = error as? StepError { return "\(failed.step) refused, \(describe(failed.error))" }
        if error is CaptureError || error is PhoneSpeechModelError { return error.localizedDescription }
        let code = (error as NSError).code
        let known = [560_557_684: " (can’t interrupt others)", 561_145_187: " (can’t start recording)",
                     561_015_905: " (can’t start playing)", 561_017_449: " (another app has priority)"]
        return "\((error as NSError).domain) \(code)\(known[code] ?? ""): \(error.localizedDescription)"
    }

    private static func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }

    private static var appState: String {
        switch UIApplication.shared.applicationState {
        case .active: return "On screen"
        case .inactive: return "Inactive"
        case .background: return "In the background"
        @unknown default: return "Unknown state"
        }
    }

    /// Seconds since iOS started this process. Near zero means uttr wasn't running.
    private static var processAge: Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1_000_000
    }
}

enum CaptureError: LocalizedError {
    case noInput, silent, noWords

    var errorDescription: String? {
        switch self {
        case .noInput: return "no microphone available"
        case .silent: return "no sound arrived"
        case .noWords: return "no words in that"
        }
    }
}

/// The microphone through AVAudioEngine, as 16 kHz mono 16-bit PCM. Audio arrives on Core
/// Audio's own thread, so the lock guards what was heard.
private final class Capture: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var heard = Data()

    var isRunning: Bool { engine.isRunning }
    var hasAudio: Bool { lock.withLock { !heard.isEmpty } }

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(PCM.sampleRate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: format, to: target) else { throw CaptureError.noInput }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.take(buffer, converter)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    func stop() -> Data {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return lock.withLock { heard }
    }

    private func take(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter) {
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
        var isSupplied = false
        _ = converter.convert(to: output, error: nil) { _, status in
            status.pointee = isSupplied ? .noDataNow : .haveData
            defer { isSupplied = true }
            return isSupplied ? nil : buffer
        }
        guard output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return }
        lock.withLock { heard.append(Data(bytes: samples, count: Int(output.frameLength) * 2)) }
    }
}
