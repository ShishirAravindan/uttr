import Combine
import Foundation

/// The microphone, as the session sees it. Audio is 16 kHz mono 16-bit PCM.
@MainActor
protocol DictationMicrophone: AnyObject {
    /// The microphone stopped by itself: a call, another app, or a refused start.
    var onInterrupted: ((_ reason: String) -> Void)? { get set }
    /// The recording reached its longest allowed length.
    var onLimit: (() -> Void)? { get set }
    func start()
    /// Closes the microphone and hands back what it heard.
    func stop() -> Data
}

@MainActor
protocol DictationModel: AnyObject {
    var isReady: Bool { get }
    /// Joins a load that is already under way.
    func prepare() async throws
    func transcribe(_ pcm: Data) async throws -> String
}

/// Press, speak, press: the same toggle as the desktop hotkey, with one insertion at the end.
///
/// Transcriptions run one at a time and insert in the order they were spoken, so a new
/// recording can start while the previous one is still being written.
@MainActor
final class DictationSession: ObservableObject {
    enum Phase: Equatable {
        case loading, rest, listening, transcribing, delivered
        case failed(String)
        /// Something only the person can fix, such as Full Access.
        case blocked(String)
    }

    @Published private(set) var phase: Phase = .loading

    /// Types the text where the cursor is.
    var deliver: (String) -> Void = { _ in }
    /// Keeps the text in history. Always called before `deliver`.
    var save: (String) -> Void = { _ in }
    var onListeningChanged: (Bool) -> Void = { _ in }

    private let microphone: DictationMicrophone
    private let model: DictationModel
    private let flashSeconds: (_ failed: Bool) -> Double

    private var isListening = false
    private var pending = 0
    private var blocked: String?
    private var loadFailure: String?
    private var flash: Phase?
    private var flashReset: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var lastRun: Task<Void, Never>?
    /// Bumped when the keyboard goes away. Text spoken before that belongs to a field that
    /// may no longer be there, so it is saved and not typed.
    private var appearance = 0

    init(microphone: DictationMicrophone, model: DictationModel,
         flashSeconds: @escaping (_ failed: Bool) -> Double = { $0 ? 2.6 : 0.8 }) {
        self.microphone = microphone
        self.model = model
        self.flashSeconds = flashSeconds
        microphone.onInterrupted = { [weak self] in self?.interrupted($0) }
        microphone.onLimit = { [weak self] in self?.finish() }
    }

    // MARK: - Keyboard lifecycle

    /// The keyboard came on screen. Choosing it is the intent, so the model loads now.
    func appear(blocked reason: String?) {
        blocked = reason
        if reason == nil { load() }
        update()
    }

    func disappear() {
        if isListening { finish() }
        appearance += 1
    }

    // MARK: - The one control

    func press() {
        guard blocked == nil else { return }
        if isListening { return finish() }
        if loadFailure != nil {
            load()
            return update()
        }
        // Speaking doesn't need the model, so a load in progress never holds it up.
        flash = nil
        isListening = true
        onListeningChanged(true)
        update()
        microphone.start()
    }

    private func finish() {
        guard isListening else { return }
        isListening = false
        onListeningChanged(false)
        accept(microphone.stop())
    }

    private func interrupted(_ reason: String) {
        guard isListening else { return }
        isListening = false
        onListeningChanged(false)
        let heard = microphone.stop()
        // Words spoken before a call came in are still worth having.
        if PCM.seconds(heard) >= PCM.shortest { accept(heard) } else { show(.failed(reason)) }
    }

    private func accept(_ pcm: Data) {
        // A press and an immediate second press is a change of mind.
        guard PCM.seconds(pcm) >= PCM.shortest else { return update() }
        guard PCM.peak(pcm) >= PCM.quietest else { return show(.failed("Didn’t hear anything")) }

        pending += 1
        let spokenIn = appearance
        let previous = lastRun
        // Holds the session until the words are written, even if the keyboard is gone by then.
        lastRun = Task {
            await previous?.value
            await write(pcm, spokenIn: spokenIn)
        }
        update()
    }

    private func write(_ pcm: Data, spokenIn: Int) async {
        do {
            if !model.isReady { try await model.prepare() }
            let text = try await model.transcribe(pcm).trimmingCharacters(in: .whitespacesAndNewlines)
            pending -= 1
            guard !text.isEmpty else { return show(.failed("No words in that")) }
            save(text)
            guard spokenIn == appearance else { return update() }
            deliver(text)
            show(.delivered)
        } catch {
            pending -= 1
            show(.failed(error.localizedDescription))
        }
    }

    // MARK: - Model

    private func load() {
        guard loading == nil, !model.isReady else { return }
        loadFailure = nil
        loading = Task { [weak self, model] in
            do { try await model.prepare() } catch { self?.loadFailure = error.localizedDescription }
            self?.loading = nil
            self?.update()
        }
    }

    // MARK: - What is shown

    private func show(_ result: Phase) {
        flashReset?.cancel()
        flash = result
        update()
        var failed = false
        if case .failed = result { failed = true }
        let seconds = flashSeconds(failed)
        flashReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.flash = nil
            self?.update()
        }
    }

    /// Derived from state, never set directly, so a late result can't cover a newer one.
    private func update() {
        let next: Phase
        if let blocked { next = .blocked(blocked) }
        else if isListening { next = .listening }
        else if pending > 0 { next = model.isReady ? .transcribing : .loading }
        else if let flash { next = flash }
        else if let loadFailure { next = .failed(loadFailure) }
        else { next = model.isReady ? .rest : .loading }
        if next != phase { phase = next }
    }
}

enum PCM {
    static let sampleRate = 16_000
    static let shortest = 0.3
    /// About −46 dBFS. A silent or muted microphone peaks well below this.
    static let quietest: Float = 0.005
    static let longest = 300.0

    static func seconds(_ pcm: Data) -> Double {
        Double(pcm.count / 2) / Double(sampleRate)
    }

    static func peak(_ pcm: Data) -> Float {
        samples(pcm).reduce(0) { max($0, abs($1)) }
    }

    static func samples(_ pcm: Data) -> [Float] {
        let count = pcm.count / 2
        var values = [Int16](repeating: 0, count: count)
        _ = values.withUnsafeMutableBytes { pcm.copyBytes(to: $0, count: count * 2) }
        return values.map { Float(Int16(littleEndian: $0)) / 32768 }
    }
}

enum Insertion {
    /// Dictated text, spaced from whatever is already before the cursor.
    static func text(_ text: String, after before: String?) -> String {
        guard let last = before?.last, let first = text.first else { return text }
        let joins = last.isWhitespace || "([{“‘\"'/@#-—".contains(last) || ".,;:!?)".contains(first)
        return joins ? text : " " + text
    }
}
