import Foundation

@main
struct SpeechModelTests {
    static func main() throws {
        checkProgress()
        checkUpdates()
        try checkDirectorySize()
        print("Speech model tests passed")
    }

    static func checkProgress() {
        precondition(SpeechModelStatus.during(.listingFiles, fraction: 0) == .downloading(percent: 0))
        precondition(SpeechModelStatus.during(.downloading(totalFiles: 20), fraction: 0.175) == .downloading(percent: 35))
        precondition(SpeechModelStatus.during(.downloading(totalFiles: 20), fraction: 0.5) == .downloading(percent: 100))
        precondition(SpeechModelStatus.during(.downloading(totalFiles: 20), fraction: 0.9) == .downloading(percent: 100))
        precondition(SpeechModelStatus.during(.downloading(totalFiles: 0), fraction: 0.5) == .loading(retryHint: false),
                     "a cached model downloads nothing")
        precondition(SpeechModelStatus.during(.compiling, fraction: 0.75) == .loading(retryHint: false))
    }

    static func checkUpdates() {
        let downloading = SpeechModelStatus.downloading(percent: 10)
        let loading = SpeechModelStatus.loading(retryHint: false)
        let pressed = SpeechModelStatus.loading(retryHint: true)
        precondition(loading.updated(with: downloading) == downloading)
        precondition(downloading.updated(with: loading) == loading)
        precondition(pressed.updated(with: loading) == pressed)
        precondition(pressed.updated(with: downloading) == downloading)
        precondition(SpeechModelStatus.ready.updated(with: downloading) == .ready)
        precondition(SpeechModelStatus.failed("offline").updated(with: loading) == .failed("offline"))
    }

    static func checkDirectorySize() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("uttr-size-\(UUID().uuidString)")
        let model = root.appendingPathComponent("model/nested")
        try files.createDirectory(at: model, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let directory = root.appendingPathComponent("model")
        precondition(DirectorySize.allocatedBytes(at: directory) == 0)

        let weights = model.appendingPathComponent("weights")
        try Data(repeating: 1, count: 1_000_000).write(to: weights)
        let size = DirectorySize.allocatedBytes(at: directory) ?? 0
        precondition(size >= 1_000_000)

        try files.linkItem(at: weights, to: directory.appendingPathComponent("hard-link"))
        try Data(repeating: 1, count: 1_000_000).write(to: root.appendingPathComponent("outside"))
        try files.createSymbolicLink(at: directory.appendingPathComponent("symbolic-link"),
                                     withDestinationURL: root.appendingPathComponent("outside"))
        precondition(DirectorySize.allocatedBytes(at: directory) == size, "links add nothing")
    }
}
