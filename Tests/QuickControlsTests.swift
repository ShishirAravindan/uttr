import Foundation

@main
struct QuickControlsTests {
    static func main() {
        checkSpeedSteps()
        checkLastResult()
        checkAge()
        print("Quick Controls tests passed")
    }

    static func checkSpeedSteps() {
        let range = 0.5...2.0
        func step(_ rate: Double, _ faster: Bool) -> Double? {
            QuickControls.playbackRate(after: rate, faster: faster, in: range)
        }
        precondition(step(1.0, true) == 1.25 && step(1.0, false) == 0.75)
        precondition(step(1.05, true) == 1.25 && step(1.05, false) == 1.0)
        precondition(step(1.2499999999, true) == 1.5 && step(1.2500000001, false) == 1.0)
        precondition(step(1.95, true) == 2.0 && step(0.55, false) == 0.5)
        precondition(step(2.0, true) == nil && step(0.5, false) == nil)
        precondition(step(1.9999999999, true) == nil && step(0.5000000001, false) == nil)
        precondition(step(2.0, false) == 1.75 && step(0.5, true) == 0.75)
    }

    static func checkLastResult() {
        precondition(QuickControls.lastResult(in: []) == nil)
        let read = TranscriptionEntry(text: "Read this.", kind: .readAloud)
        precondition(QuickControls.lastResult(in: [read]) == nil)

        let dictated = TranscriptionEntry(text: "Ship it.", originalText: "um ship it")
        let instructed = TranscriptionEntry(text: "Shorter.", kind: .cleanup, originalText: "A longer one.")
        let picked = QuickControls.lastResult(in: [read, instructed, dictated])
        precondition(picked?.id == instructed.id && picked?.originalText == "A longer one.")
        precondition(QuickControls.lastResult(in: [read, dictated, instructed])?.originalText == "um ship it")

        // An untidied result has no original, even when an older one does.
        let plain = TranscriptionEntry(text: "Plain.", originalText: "Plain.")
        precondition(QuickControls.lastResult(in: [plain, dictated])?.originalText == nil)
    }

    static func checkAge() {
        let now = Date()
        func age(_ seconds: TimeInterval) -> String {
            QuickControls.age(of: now.addingTimeInterval(-seconds), now: now)
        }
        precondition(age(-5) == "just now" && age(0) == "just now" && age(59) == "just now")
        precondition(age(60) == "1 min ago" && age(120) == "2 min ago" && age(3599) == "59 min ago")
        precondition(age(3600) == "1 hr ago" && age(86_399) == "23 hr ago")
        precondition(age(86_400) == "1 day ago" && age(259_200) == "3 days ago")
    }
}

extension TranscriptionEntry: Equatable {
    static func == (lhs: TranscriptionEntry, rhs: TranscriptionEntry) -> Bool { lhs.id == rhs.id }
}
