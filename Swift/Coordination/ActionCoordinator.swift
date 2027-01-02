import Foundation

enum HistoryRecord {
    case dictation(text: String, audioFileName: String?, original: String?)
    case cleanup(text: String, original: String)
    case readAloud(text: String)
}

enum ActionOutcome: Equatable {
    case success
    /// The frontmost app changed, so the text waits on the clipboard instead.
    case leftOnClipboard
    case failure(String)
}

enum ReadAloudPlayback: Equatable {
    case readingSelection
    case loadingVoice
    case buffering(SpeechSection?)
    case playing(SpeechSection?)

    var canSkip: Bool {
        switch self {
        case .readingSelection, .loadingVoice: return false
        case .buffering(let section):
            return SpeechStatus(isBuffering: true, section: section).canSkip
        case .playing(let section):
            return SpeechStatus(isBuffering: false, section: section).canSkip
        }
    }

    var title: String {
        switch self {
        case .readingSelection: return "Reading selection…"
        case .loadingVoice: return "Loading voice…"
        case .buffering: return "Buffering…"
        case .playing(let section?): return "\(section.number) of \(section.count)"
        case .playing(nil): return "Reading"
        }
    }
}

enum SpeechModelState {
    case loading, ready, failed
}

enum CleanupAction { case dictation, selection }

enum Delivery: Equatable {
    case pasted, failed, leftOnClipboard
}

/// Status feedback, driven from coordinator transitions only.
@MainActor
protocol ActionFeedback: AnyObject {
    func render(_ phase: StatusPhase)
    func recordingStarted()
    func recordingStopped()
    func modelLoading()
    func ignored()
    /// `flash` is false when something else owns the icon, so a finished run never
    /// covers a recording in progress.
    func report(_ outcome: ActionOutcome, flash: Bool)
}

/// Everything the coordinator touches outside itself, so tests can substitute fakes.
@MainActor
struct ActionServices {
    typealias VoicePreparation = @MainActor (() -> Void) async -> Void
    var speechModel: @MainActor () -> SpeechModelState
    var retrySpeechModel: @MainActor () -> Void
    var startCapture: @MainActor () throws -> Void
    var stopCapture: @MainActor () -> URL?
    var transcribe: @MainActor (URL) async throws -> String
    var discardAudio: @MainActor (URL) -> Void
    var dictationCleanupEnabled: @MainActor () -> Bool
    var accessibilityGranted: @MainActor () -> Bool
    var instructAvailable: @MainActor () -> Bool
    var closeQuickControls: @MainActor () -> Bool = { false }
    var waitForKeyboard: @MainActor () async throws -> Void = { try await Task.sleep(for: .milliseconds(50)) }
    var readSelection: @MainActor () async -> String?
    var speak: @MainActor (String, @escaping (SpeechCompletion) -> Void) -> Void
    var stopSpeech: @MainActor () -> Void
    var frontmostPID: @MainActor () -> pid_t?
    var paste: @MainActor (String, @escaping @MainActor (Bool) -> Void) -> Void
    var copyToClipboard: @MainActor (String) -> Void
    var record: @MainActor (HistoryRecord) -> Void
    var prepareVoice: @MainActor () -> VoicePreparation
    var skipSpeech: @MainActor () -> Void = {}
    var prepareCleanup: @MainActor (CleanupAction) -> (@MainActor (String) async throws -> CleanupResult)
}

/// Owns what the app is doing: one foreground state, one task per run, and the
/// policy that decides what a new request does to it. Feedback follows state.
@MainActor
final class ActionCoordinator {
    private struct Run {
        var task: Task<Void, Never>?
        var transcript: String?
        var audioFileName: String?
    }

    private let services: ActionServices
    private let feedback: ActionFeedback
    private let logger: Logger
    var onIdleChanged: ((Bool) -> Void)?
    private(set) var state: ActionState = .idle {
        didSet {
            notifyIdleChange()
            let active = state.priority == .tts
            if active != (oldValue.priority == .tts) { onReadAloudActivityChanged?(active) }
            switch state {
            case .readingSelection: readAloudPlayback = .readingSelection
            case .preparingVoice: readAloudPlayback = .loadingVoice
            case .speaking: readAloudPlayback = .buffering(nil)
            default: readAloudPlayback = nil
            }
            stallTimer?.cancel()
            stallTimer = nil
            if case .speaking = state { awaitingAudio = true } else { awaitingAudio = false }
        }
    }
    private(set) var readAloudPlayback: ReadAloudPlayback? {
        didSet {
            if readAloudPlayback != oldValue {
                onReadAloudPlaybackChanged?(readAloudPlayback)
            }
        }
    }
    var onReadAloudPlaybackChanged: ((ReadAloudPlayback?) -> Void)?
    var onReadAloudActivityChanged: ((Bool) -> Void)?
    private var runs: [Int: Run] = [:] {
        didSet { notifyIdleChange() }
    }

    // A second recording can finish before an earlier transcription or paste.
    private var wasIdle = true
    private func notifyIdleChange() {
        let idle = state == .idle && runs.isEmpty && !isShutDown
        guard idle != wasIdle else { return }
        wasIdle = idle
        onIdleChanged?(idle)
    }

    private var lastRun = 0
    private var lastPhase: StatusPhase = .ready
    private var cancelled: [Task<Void, Never>] = []
    private var isShutDown = false
    private let stallDelay: Duration
    private var stallTimer: Task<Void, Never>?
    /// Speech has not started, or has paused long enough to show.
    private var awaitingAudio = false
    private var captureCleanup: (@MainActor (String) async throws -> CleanupResult)?

    init(services: ActionServices, feedback: ActionFeedback, stallDelay: Duration = .milliseconds(300),
         logger: Logger = Logger(componentName: "ActionCoordinator")) {
        self.services = services
        self.feedback = feedback
        self.stallDelay = stallDelay
        self.logger = logger
    }

    /// Runs finishing in the background keep the icon busy while the foreground is idle.
    var phase: StatusPhase {
        if state == .idle, !runs.isEmpty { return .processing }
        if awaitingAudio { return .loading }
        return state.phase
    }

    // MARK: - Requests

    func request(_ request: ActionRequest) {
        guard !isShutDown else { return }
        let decision = decide(request)
        switch decision {
        case .reject(let why):
            logger.log("\(request) ignored: \(why)", level: .info)
            feedback.ignored()
        case .cancel:
            preempt()
            sync()
        case .accept, .replace:
            // Checked before anything is stopped, so a refusal leaves the current action alone.
            if let refusal = refusal(for: request) {
                refusal()
                return
            }
            if decision == .replace { preempt() }
            begin(request)
            sync()
        }
    }

    func updateReadAloudPlayback(_ status: SpeechStatus) {
        guard case .speaking = state else { return }
        readAloudPlayback = status.isBuffering ? .buffering(status.section) : .playing(status.section)
        if status.isBuffering { startStallTimer() } else {
            stallTimer?.cancel()
            stallTimer = nil
            awaitingAudio = false
        }
        sync()
    }

    /// Short gaps between sections keep the speaking icon.
    private func startStallTimer() {
        guard !awaitingAudio, stallTimer == nil else { return }
        stallTimer = Task { [weak self, stallDelay] in
            try? await Task.sleep(for: stallDelay)
            guard let self, !Task.isCancelled else { return }
            stallTimer = nil
            awaitingAudio = true
            sync()
        }
    }

    func skipReadAloud() {
        guard case .speaking = state, readAloudPlayback?.canSkip == true else { return }
        services.skipSpeech()
    }

    func captureInterrupted() {
        guard state == .capturing else { return }
        state = .idle
        captureCleanup = nil
        logger.log("Recording interrupted — device stopped unexpectedly", level: .error)
        conclude(nil, .failure("Microphone disconnected"))
    }

    func stopReadAloud() {
        guard state.priority == .tts else { return }
        preempt()
        sync()
    }

    private func speechEnded(_ completion: SpeechCompletion, run: Int) {
        guard state == .speaking(run: run) else { return }
        switch completion {
        case .finished: conclude(run, nil)
        case .failed(let message): conclude(run, .failure(message))
        }
    }

    /// Cancels every run. A transcript still being cleaned is kept in history as it was.
    func shutDown() {
        guard !isShutDown else { return }
        isShutDown = true
        captureCleanup = nil
        if state == .capturing { _ = services.stopCapture() }
        for run in runs.values {
            if let text = run.transcript {
                services.record(.dictation(text: text, audioFileName: run.audioFileName, original: nil))
            }
            run.task?.cancel()
        }
        runs = [:]
        let wasSpeaking = state.priority == .tts
        state = .idle
        if wasSpeaking { services.stopSpeech() }
    }

    // MARK: - Policy

    private func decide(_ request: ActionRequest) -> ActionDecision {
        // A dictation still cleaning up in the background owns the cleanup model.
        if request == .instruct, runs.values.contains(where: { $0.transcript != nil }) {
            return .reject(.busy)
        }
        return ActionPolicy.decide(state, request)
    }

    private func refusal(for request: ActionRequest) -> (() -> Void)? {
        switch request {
        case .toggleRecord:
            guard state != .capturing else { return nil }
            switch services.speechModel() {
            case .ready: return nil
            case .loading:
                logger.log("Recording blocked — transcription model still loading", level: .warning)
                return { [feedback] in feedback.modelLoading() }
            case .failed:
                logger.log("Recording blocked — retrying the transcription model", level: .warning)
                return { [services] in services.retrySpeechModel() }
            }
        case .instruct:
            if !services.accessibilityGranted() {
                return { [self] in conclude(nil, .failure("Cleanup needs Accessibility permission")) }
            }
            if !services.instructAvailable() {
                return { [self] in conclude(nil, .failure(CleanupOutcome.unavailable.selectionMessage)) }
            }
            return nil
        case .readAloud:
            guard !services.accessibilityGranted() else { return nil }
            return { [self] in conclude(nil, .failure("Read aloud needs Accessibility permission")) }
        }
    }

    /// Winds down the foreground action for a higher-priority request.
    private func preempt() {
        switch state {
        case .speaking:
            state = .idle
            services.stopSpeech()
        case .preparingVoice(let run):
            // Selection copying has already completed. Never queue another action behind a download.
            runs.removeValue(forKey: run)?.task?.cancel()
            state = .idle
        case .readingSelection(let run), .instructing(let run, .reading, _), .instructing(let run, .cleaning, _):
            cancel(run)
            state = .idle
        case .cleaning(let run, _):
            abortCleaning(run)
        default:
            break
        }
    }

    private func begin(_ request: ActionRequest) {
        switch request {
        case .toggleRecord: if state == .capturing { stopCapture() } else { startCapture() }
        case .instruct: startInstruct()
        case .readAloud: startReadAloud()
        }
    }

    // MARK: - Runs

    private func newRun(_ body: @escaping @MainActor (ActionCoordinator, Int) async -> Void) -> Int {
        lastRun += 1
        let id = lastRun
        runs[id] = Run()
        runs[id]?.task = Task { [weak self] in
            guard let self else { return }
            await body(self, id)
        }
        return id
    }

    private func isActive(_ run: Int) -> Bool { !isShutDown && runs[run] != nil }

    private func cancel(_ run: Int) {
        guard let task = runs.removeValue(forKey: run)?.task else { return }
        task.cancel()
        cancelled.append(task)
    }

    /// A cancelled selection read may still be mid-copy; the next read waits for it.
    private func drainCancelled() async {
        let pending = cancelled
        cancelled = []
        for task in pending { await task.value }
    }

    /// Sets the foreground state only if the run is still in front.
    private func setStage(_ run: Int, _ new: ActionState) {
        if state.run == run { state = new }
    }

    private func sync() {
        let current = phase
        guard current != lastPhase else { return }
        lastPhase = current
        feedback.render(current)
    }

    /// Ends a run and reports how it went. The result only flashes when the icon is free.
    private func conclude(_ run: Int?, _ outcome: ActionOutcome?) {
        if let run {
            runs[run] = nil
            if state.run == run { state = .idle }
        }
        guard let outcome else { return sync() }
        if phase == .ready {
            lastPhase = .ready
            feedback.report(outcome, flash: true)
        } else {
            sync()
            feedback.report(outcome, flash: false)
        }
    }

    private func concludeDelivery(_ run: Int, _ delivery: Delivery, failure: String) {
        switch delivery {
        case .pasted: conclude(run, .success)
        case .leftOnClipboard: conclude(run, .leftOnClipboard)
        case .failed: conclude(run, .failure(failure))
        }
    }

    private func readSelection() async -> String? {
        let target = services.frontmostPID()
        if services.closeQuickControls() {
            do { try await services.waitForKeyboard() } catch { return nil }
            guard !Task.isCancelled, !isShutDown, let target, services.frontmostPID() == target else { return nil }
        }
        return await services.readSelection()
    }

    private func deliver(_ text: String, target: pid_t?, done: @escaping @MainActor (Delivery) -> Void) {
        guard target != nil, services.frontmostPID() == target, services.closeQuickControls() else {
            return pasteIfFocused(text, target: target, done: done)
        }
        Task { @MainActor [weak self] in
            guard let self, !isShutDown else { return }
            do { try await services.waitForKeyboard() } catch {
                if !isShutDown { done(.failed) }
                return
            }
            guard !isShutDown else { return }
            pasteIfFocused(text, target: target, done: done)
        }
    }

    /// Check focus after any keyboard handoff, immediately before posting the paste.
    private func pasteIfFocused(_ text: String, target: pid_t?, done: @escaping @MainActor (Delivery) -> Void) {
        guard let target, services.frontmostPID() == target else {
            logger.log("Cannot confirm the original app; leaving the text on the clipboard", level: .info)
            services.copyToClipboard(text)
            done(.leftOnClipboard)
            return
        }
        services.paste(text) { done($0 ? .pasted : .failed) }
    }

    // MARK: - Dictation

    private func startCapture() {
        do {
            captureCleanup = services.prepareCleanup(.dictation)
            try services.startCapture()
            state = .capturing
            feedback.recordingStarted()
            logger.log("Recording started")
        } catch {
            captureCleanup = nil
            logger.logError(error, context: "Failed to start recording")
            conclude(nil, .failure("Failed to start recording"))
        }
    }

    private func stopCapture() {
        guard let url = services.stopCapture() else {
            captureCleanup = nil
            state = .idle
            logger.log("Failed to get audio file", level: .error)
            conclude(nil, .failure("Failed to save audio file"))
            return
        }
        feedback.recordingStopped()
        let target = services.frontmostPID()
        guard let cleanup = captureCleanup else { return }
        captureCleanup = nil
        let run = newRun { coordinator, run in await coordinator.transcribe(run, url, target, cleanup) }
        state = .transcribing(run: run, target: target)
    }

    private func transcribe(_ run: Int, _ url: URL, _ target: pid_t?, _ cleanup: @MainActor (String) async throws -> CleanupResult) async {
        let text: String
        do {
            text = try await services.transcribe(url)
        } catch {
            guard isActive(run) else { return }
            // No history entry will own this recording, so nothing else deletes it.
            services.discardAudio(url)
            logger.logError(error, context: "Transcription failed")
            conclude(run, .failure("Transcription failed: \(error.localizedDescription)"))
            return
        }
        guard isActive(run) else { return }
        logger.log("Transcription completed successfully", level: .info)
        let audio = url.lastPathComponent
        guard services.dictationCleanupEnabled() else {
            finishDictation(run, .original(text, .unchanged), audio: audio, original: nil, target: target)
            return
        }
        runs[run]?.transcript = text
        runs[run]?.audioFileName = audio
        setStage(run, .cleaning(run: run, target: target))
        sync()
        // Anything but a clean result delivers the transcript as it was.
        let result: CleanupResult
        do {
            result = try await cleanup(text)
        }
        catch {
            guard isActive(run) else { return }
            services.record(.dictation(text: text, audioFileName: audio, original: nil))
            logger.logError(error, context: "Dictation cleanup failed")
            conclude(run, .failure("Cleanup failed: \(error.localizedDescription)"))
            return
        }
        guard isActive(run) else { return }
        logger.log("Dictation cleanup: \(result.outcome.rawValue)", level: .info)
        finishDictation(run, result, audio: audio, original: result.original, target: target)
    }

    /// Recording during cleanup delivers the transcript as it was, right away.
    private func abortCleaning(_ run: Int) {
        let aborted = runs[run]
        let target: pid_t? = { if case .cleaning(_, let target) = state { return target } else { return nil } }()
        cancel(run)
        state = .idle
        guard let text = aborted?.transcript else { return }
        finishDictation(run, .original(text, .failed), audio: aborted?.audioFileName, original: text, target: target)
    }

    private func finishDictation(_ run: Int, _ result: CleanupResult, audio: String?, original: String?, target: pid_t?) {
        services.record(.dictation(text: result.text, audioFileName: audio, original: original))
        // No sync: the paste settles within a run-loop turn, and the icon keeps its last phase.
        setStage(run, .inserting(run: run, target: target))
        deliver(result.text, target: target) { [weak self] delivery in
            self?.concludeDelivery(run, delivery, failure: "Failed to paste text at cursor")
        }
    }

    // MARK: - Instruct

    private func startInstruct() {
        let target = services.frontmostPID()
        let cleanup = services.prepareCleanup(.selection)
        let run = newRun { coordinator, run in await coordinator.runInstruct(run, target, cleanup) }
        state = .instructing(run: run, stage: .reading, target: target)
    }

    private func runInstruct(_ run: Int, _ target: pid_t?, _ cleanup: @MainActor (String) async throws -> CleanupResult) async {
        await drainCancelled()
        guard isActive(run) else { return }
        let selection = await readSelection()
        guard isActive(run) else { return }
        guard let selection else { return conclude(run, .failure("No text selected")) }
        setStage(run, .instructing(run: run, stage: .cleaning, target: target))
        sync()
        let result: CleanupResult
        do {
            result = try await cleanup(selection)
        } catch {
            guard isActive(run) else { return }
            let message = (error as? LocalCleanupError).map { "Cleanup failed: \($0.localizedDescription)" } ?? "Cleanup failed"
            return conclude(run, .failure(message))
        }
        guard isActive(run) else { return }
        logger.log("Selection cleanup: \(result.outcome.rawValue)", level: .info)
        switch result.outcome {
        case .cleaned:
            services.record(.cleanup(text: result.text, original: result.original))
            setStage(run, .instructing(run: run, stage: .inserting, target: target))
            deliver(result.text, target: target) { [weak self] delivery in
                self?.concludeDelivery(run, delivery, failure: "Failed to paste the cleaned text")
            }
        case .unchanged:
            conclude(run, .success)
        default:
            conclude(run, .failure(result.outcome.selectionMessage))
        }
    }

    // MARK: - Read aloud

    private func startReadAloud() {
        let prepare = services.prepareVoice()
        let run = newRun { coordinator, run in await coordinator.runReadAloud(run, prepare: prepare) }
        state = .readingSelection(run: run)
    }

    private func runReadAloud(_ run: Int, prepare: ActionServices.VoicePreparation) async {
        await drainCancelled()
        guard isActive(run) else { return }
        let selection = await readSelection()
        guard isActive(run) else { return }
        guard let selection else { return conclude(run, .failure("No text selected")) }
        await prepare { [self] in
            guard isActive(run) else { return }
            state = .preparingVoice(run: run)
            sync()
        }
        guard isActive(run) else { return }
        runs[run] = nil
        services.record(.readAloud(text: selection))
        state = .speaking(run: run)
        sync()
        services.speak(selection) { [weak self] completion in
            self?.speechEnded(completion, run: run)
        }
    }
}
