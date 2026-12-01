import Foundation

/// Runs the cleanup engine against a fake backend. No model, clipboard, or history.
@main
struct CleanupEngineChecks {
    @MainActor
    static func main() async throws {
        // Fail rather than hang if a continuation is not resumed.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 30)
            FileHandle.standardError.write(Data("Cleanup checks timed out\n".utf8))
            exit(1)
        }
        try await checkSkips()
        try await checkCleaned()
        try await checkFailure()
        try await checkDirectOutput()
        try await checkSlowAndBusy()
        try await checkCancellationAndShutDown()
        try await checkCancellationBeforeResult()
        print("Cleanup checks passed")
    }

    @MainActor
    static func checkSkips() async throws {
        let backend = FakeBackend()
        let cleanup = TextCleanup(backend: backend)
        try await expect(cleanup, "  \n", .unchanged, text: "  \n")
        backend.isAvailable = false
        try await expect(cleanup, "A thought.", .unavailable, text: "A thought.")
        backend.isAvailable = true
        backend.supportsText = false
        try await expect(cleanup, "Une pensée.", .unsupportedLanguage, text: "Une pensée.")
        backend.supportsText = true
        let long = String(repeating: "A", count: TextCleanup.maxCharacters + 1)
        try await expect(cleanup, long, .tooLong, text: long)
        precondition(backend.calls.isEmpty)
    }

    @MainActor
    static func checkCleaned() async throws {
        let backend = FakeBackend()
        let cleanup = TextCleanup(backend: backend)
        backend.output = "  I think we should ship.  "
        let result = try await cleanup.clean("Um I think we should ship.\n", instructions: "Clean.")
        precondition(result.outcome == .cleaned)
        precondition(result.original == "Um I think we should ship.\n")
        precondition(result.text == "I think we should ship.\n")
        precondition(backend.calls == ["Um I think we should ship."])
        precondition(backend.instructions == ["Clean."])

        backend.output = "Already clean."
        try await expect(cleanup, "Already clean.", .unchanged, text: "Already clean.")
    }

    @MainActor
    static func checkFailure() async throws {
        let backend = FakeBackend()
        backend.error = URLError(.unknown)
        let cleanup = TextCleanup(backend: backend)
        try await expect(cleanup, "Um, keep this.", .failed, text: "Um, keep this.")
    }

    @MainActor
    static func checkDirectOutput() async throws {
        let backend = FakeBackend()
        let cleanup = TextCleanup(backend: backend)
        backend.output = "  \n"
        try await expect(cleanup, "Keep this.", .failed, text: "Keep this.")
        backend.output = "Changed 20 to 2."
        try await expect(cleanup, "Changed 20 to 20.", .cleaned, text: "Changed 20 to 2.")
    }

    @MainActor
    static func checkSlowAndBusy() async throws {
        let backend = FakeBackend()
        backend.hold = true
        backend.output = "A slow model."
        let cleanup = TextCleanup(backend: backend)
        let request = Task { try await cleanup.clean("Um, a slow model.", instructions: "") }
        await settle()
        try await Task.sleep(nanoseconds: 10_200_000_000)
        try await expect(cleanup, "Another request.", .busy, text: "Another request.")
        backend.release()
        let result = try await request.value
        precondition(result.outcome == .cleaned && result.text == "A slow model.")
    }

    @MainActor
    static func checkCancellationAndShutDown() async throws {
        let backend = FakeBackend()
        backend.hold = true
        let cleanup = TextCleanup(backend: backend)
        let request = Task { try await cleanup.clean("Um, cancel me.", instructions: "") }
        await settle()
        request.cancel()
        do {
            _ = try await request.value
            preconditionFailure("A cancelled request should throw")
        } catch is CancellationError {}

        try await expect(cleanup, "Another request.", .busy, text: "Another request.")
        precondition(backend.calls == ["Um, cancel me."], "cancelled generation must not overlap")

        var finished = false
        let shutDown = Task { await cleanup.shutDown(); finished = true }
        await settle()
        precondition(!finished, "shutDown must wait for the outstanding generation")
        backend.release()
        await shutDown.value
        precondition(finished)
    }

    @MainActor
    static func checkCancellationBeforeResult() async throws {
        let backend = FakeBackend()
        backend.hold = true
        backend.output = "Late edit."
        let cleanup = TextCleanup(backend: backend)
        let request = Task { try await cleanup.clean("Original.", instructions: "") }
        await settle()
        backend.beforeReturn = { request.cancel() }
        backend.release()
        do {
            _ = try await request.value
            preconditionFailure("Cancellation before the result must throw")
        } catch is CancellationError {}
        await settle()
        backend.beforeReturn = nil
        backend.output = "Next edit."
        try await expect(cleanup, "Next original.", .cleaned, text: "Next edit.")
    }

    // MARK: - Helpers

    @MainActor
    static func expect(_ cleanup: TextCleanup, _ input: String, _ outcome: CleanupOutcome, text: String) async throws {
        let result = try await cleanup.clean(input, instructions: "Clean.")
        precondition(result.outcome == outcome, "\(input): expected \(outcome), got \(result.outcome)")
        precondition(result.text == text, "\(input): delivered \(result.text)")
        precondition(result.original == input)
    }

    @MainActor
    static func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }
}

@MainActor
final class FakeBackend: CleanupGenerating {
    var isAvailable = true
    var supportsText = true
    var output = ""
    var error: Error?
    var hold = false
    var beforeReturn: (() -> Void)?
    private(set) var calls: [String] = []
    private(set) var instructions: [String] = []
    private var held: [CheckedContinuation<Void, Never>] = []

    func supports(_ text: String) -> Bool { supportsText }

    /// Ignores cancellation while held, like a model that keeps generating.
    func generate(_ text: String, instructions: String) async throws -> String {
        calls.append(text)
        self.instructions.append(instructions)
        if hold { await withCheckedContinuation { held.append($0) } }
        if let error { throw error }
        beforeReturn?()
        return output
    }

    func release() {
        hold = false
        held.forEach { $0.resume() }
        held.removeAll()
    }
}
