import Foundation

@MainActor
private final class FakeMicrophone: DictationMicrophone {
    var onInterrupted: ((String) -> Void)?
    var onLimit: (() -> Void)?
    var heard = tone(seconds: 1)
    private(set) var isOpen = false
    private(set) var starts = 0

    func start() { isOpen = true; starts += 1 }
    func stop() -> Data { isOpen = false; return heard }
}

@MainActor
private final class FakeModel: DictationModel {
    var isReady = false
    var prepareError: Error?
    private(set) var prepares = 0
    private(set) var concurrent = 0
    private var loads: [CheckedContinuation<Void, Never>] = []
    private var runs: [CheckedContinuation<String, Error>] = []

    func prepare() async throws {
        prepares += 1
        await withCheckedContinuation { loads.append($0) }
        if let prepareError { throw prepareError }
        isReady = true
    }

    func transcribe(_ pcm: Data) async throws -> String {
        concurrent += 1
        precondition(concurrent == 1, "transcriptions overlap")
        defer { concurrent -= 1 }
        return try await withCheckedThrowingContinuation { runs.append($0) }
    }

    func finishLoad() async {
        await settle { !self.loads.isEmpty }
        loads.forEach { $0.resume() }
        loads = []
    }

    func write(_ result: Result<String, Error>) async {
        await settle { !self.runs.isEmpty }
        runs.removeFirst().resume(with: result)
    }
}

private struct Failure: LocalizedError { var errorDescription: String? { "Model broke" } }

private func tone(seconds: Double, level: Int16 = 8000) -> Data {
    let samples = (0..<Int(seconds * 16_000)).map { $0 % 2 == 0 ? level : -level }
    return samples.withUnsafeBufferPointer { Data(buffer: $0) }
}

@MainActor
private func settle(_ condition: @MainActor () -> Bool, line: UInt = #line) async {
    for _ in 0..<2000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
    preconditionFailure("timed out", line: line)
}

@main
struct KeyboardTests {
    @MainActor
    private final class Rig {
        let microphone = FakeMicrophone()
        let model = FakeModel()
        let session: DictationSession
        var typed: [String] = []
        var saved: [String] = []

        init(flash: Double = 0.02) {
            session = DictationSession(microphone: microphone, model: model, flashSeconds: { _ in flash })
            session.deliver = { [unowned self] in typed.append($0) }
            session.save = { [unowned self] in saved.append($0) }
        }

        func ready() async {
            session.appear(blocked: nil)
            await model.finishLoad()
            await settle { self.session.phase == .rest }
        }
    }

    @MainActor static func main() async {
        // Press, speak, press: one insertion, and history has it.
        var rig = Rig()
        await rig.ready()
        rig.session.press()
        precondition(rig.session.phase == .listening && rig.microphone.isOpen)
        rig.session.press()
        precondition(rig.session.phase == .transcribing && !rig.microphone.isOpen, "microphone left open")
        await rig.model.write(.success(" Hello. "))
        await settle { rig.session.phase == .delivered }
        precondition(rig.typed == ["Hello."] && rig.saved == ["Hello."])
        await settle { rig.session.phase == .rest }

        // Speaking works while the model is still loading, and the words wait for it.
        rig = Rig()
        rig.session.appear(blocked: nil)
        precondition(rig.session.phase == .loading)
        rig.session.press()
        precondition(rig.session.phase == .listening)
        rig.session.press()
        precondition(rig.session.phase == .loading)
        await rig.model.finishLoad()
        await rig.model.write(.success("Early"))
        await settle { rig.typed == ["Early"] }

        // A second recording may start before the first is written. Order is kept.
        rig = Rig()
        await rig.ready()
        rig.session.press(); rig.session.press()
        rig.session.press(); rig.session.press()
        await rig.model.write(.success("one"))
        await rig.model.write(.success("two"))
        await settle { rig.typed == ["one", "two"] }

        // An older result finishing doesn't cover a recording in progress.
        rig = Rig()
        await rig.ready()
        rig.session.press(); rig.session.press()
        rig.session.press()
        await rig.model.write(.success("one"))
        await settle { rig.typed == ["one"] }
        precondition(rig.session.phase == .listening && rig.microphone.isOpen)

        // The keyboard going away closes the microphone. The words are kept, not typed elsewhere.
        rig = Rig()
        await rig.ready()
        rig.session.press()
        rig.session.disappear()
        precondition(!rig.microphone.isOpen, "microphone open behind a hidden keyboard")
        await rig.model.write(.success("Kept"))
        await settle { rig.saved == ["Kept"] }
        precondition(rig.typed.isEmpty)

        // A change of mind, silence, and no words.
        rig = Rig()
        await rig.ready()
        rig.microphone.heard = tone(seconds: 0.1)
        rig.session.press(); rig.session.press()
        precondition(rig.session.phase == .rest)
        rig.microphone.heard = tone(seconds: 1, level: 20)
        rig.session.press(); rig.session.press()
        precondition(rig.session.phase == .failed("Didn’t hear anything"))
        rig.microphone.heard = tone(seconds: 1)
        rig.session.press(); rig.session.press()
        await rig.model.write(.success("  "))
        await settle { rig.session.phase == .failed("No words in that") }
        await settle { rig.session.phase == .rest }
        precondition(rig.typed.isEmpty && rig.saved.isEmpty)

        // An interruption keeps what was said; a refused start says why.
        rig = Rig()
        await rig.ready()
        rig.session.press()
        rig.microphone.onInterrupted?("A call")
        await rig.model.write(.success("Before the call"))
        await settle { rig.typed == ["Before the call"] }
        rig.microphone.heard = Data()
        rig.session.press()
        rig.microphone.onInterrupted?("Allow the microphone in uttr")
        precondition(rig.session.phase == .failed("Allow the microphone in uttr"))

        // The longest recording ends like a press.
        rig = Rig()
        await rig.ready()
        rig.session.press()
        rig.microphone.onLimit?()
        await rig.model.write(.success("Long"))
        await settle { rig.typed == ["Long"] }

        // A failed load stays visible, and a press tries again without recording.
        rig = Rig()
        rig.model.prepareError = Failure()
        rig.session.appear(blocked: nil)
        await rig.model.finishLoad()
        await settle { rig.session.phase == .failed("Model broke") }
        rig.model.prepareError = nil
        rig.session.press()
        precondition(rig.session.phase == .loading && rig.microphone.starts == 0)
        await rig.model.finishLoad()
        await settle { rig.session.phase == .rest }

        // Setup problems block the microphone and the model.
        rig = Rig()
        rig.session.appear(blocked: "Turn on Full Access")
        rig.session.press()
        precondition(rig.session.phase == .blocked("Turn on Full Access"))
        precondition(rig.microphone.starts == 0 && rig.model.prepares == 0)

        // Spacing.
        precondition(Insertion.text("Hi", after: nil) == "Hi")
        precondition(Insertion.text("Hi", after: "Hello.") == " Hi")
        precondition(Insertion.text("Hi", after: "Hello. ") == "Hi")
        precondition(Insertion.text("Hi", after: "line\n") == "Hi")
        precondition(Insertion.text("aside", after: "an (") == "aside")
        precondition(Insertion.text(", then", after: "First") == ", then")

        // Audio.
        precondition(PCM.seconds(tone(seconds: 0.5)) == 0.5)
        precondition(abs(PCM.peak(tone(seconds: 0.1, level: 16384)) - 0.5) < 0.001)

        print("Keyboard tests passed")
    }
}
