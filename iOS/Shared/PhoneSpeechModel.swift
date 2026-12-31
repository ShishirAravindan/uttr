import CoreML
import FluidAudio
import Foundation
import os

enum PhoneSpeechModelError: LocalizedError {
    case notDownloaded, tooLarge, damaged

    var errorDescription: String? {
        switch self {
        case .notDownloaded: return "Open uttr to download the speech model"
        case .tooLarge: return "iOS stopped uttr for using too much memory. Choose Parakeet 110M in uttr, or tap to try again"
        case .damaged: return "The speech model is damaged. Download it again in uttr"
        }
    }
}

/// Parakeet from the App Group, for the keyboard and the app.
///
/// Loads the Core ML files directly. FluidAudio's own loader deletes the model and downloads
/// it again after any failed load, which in a keyboard short of memory would throw away
/// a good download.
@MainActor
final class PhoneSpeechModel: DictationModel {
    let choice: PhoneModel
    private var manager: AsrManager?
    private var loading: Task<AsrManager, Error>?
    private(set) var loadSeconds: Double?
    private(set) var transcribeSeconds: Double?

    var isReady: Bool { manager != nil }

    init(_ choice: PhoneModel) { self.choice = choice }

    func prepare() async throws {
        if manager != nil { return }
        if let loading {
            manager = try await loading.value
            return
        }
        guard SharedStore.isDownloaded(choice) else { throw PhoneSpeechModelError.notDownloaded }
        let choice = self.choice
        let started = Date()
        let task = Task { try await Self.surviving(.load) { try await Self.load(choice) } }
        loading = task
        defer { loading = nil }
        manager = try await task.value
        loadSeconds = Date().timeIntervalSince(started)
    }

    func transcribe(_ pcm: Data) async throws -> String {
        guard let manager else { throw PhoneSpeechModelError.notDownloaded }
        var samples = PCM.samples(pcm)
        // The model needs a second of audio, and a little quiet keeps a clipped last word whole.
        samples += [Float](repeating: 0, count: max(PCM.sampleRate - samples.count, PCM.sampleRate / 4))
        let started = Date()
        let layers = choice.version.decoderLayers
        let text = try await Self.surviving(.transcription) { [samples] in
            var state = TdtDecoderState.make(decoderLayers: layers)
            return try await manager.transcribe(samples, decoderState: &state).text
        }
        transcribeSeconds = Date().timeIntervalSince(started)
        return text
    }

    // MARK: - Memory limit

    private enum Work { case load, transcription }
    private static var isWorking = false

    /// Runs work that may exceed the keyboard's memory limit, which ends the process and
    /// leaves the count raised. Only a finished transcription proves the model fits.
    private static func surviving<T>(_ kind: Work, _ work: () async throws -> T) async throws -> T {
        let before = SharedStore.unfinishedWork
        if before >= 2 {
            SharedStore.unfinishedWork = 0
            throw PhoneSpeechModelError.tooLarge
        }
        SharedStore.unfinishedWork = before + 1
        isWorking = true
        defer {
            isWorking = false
            SharedStore.unfinishedWork = kind == .load ? before : 0
        }
        return try await work()
    }

    /// The keyboard is leaving. iOS may end the suspended process, which says nothing about memory.
    static func willSuspend() {
        if isWorking { SharedStore.unfinishedWork = max(0, SharedStore.unfinishedWork - 1) }
    }

    // MARK: - Files

    /// Downloads into the App Group. Run by the app only; files already there are kept.
    static func download(_ choice: PhoneModel, onProgress: @escaping @MainActor (SpeechModelStatus) -> Void) async throws {
        var directory = SharedStore.modelsDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)

        try await DownloadUtils.downloadRepo(choice.repo, to: directory) { progress in
            guard case .downloading(_, let total) = progress.phase else { return }
            let status = SpeechModelStatus.during(.downloading(totalFiles: total), fraction: progress.fractionCompleted)
            DispatchQueue.main.async { MainActor.assumeIsolated { onProgress(status) } }
        }
        SharedStore.setDownloaded(choice, true)
    }

    static func remove(_ choice: PhoneModel) {
        SharedStore.setDownloaded(choice, false)
        try? FileManager.default.removeItem(at: choice.directory)
    }

    nonisolated private static func load(_ choice: PhoneModel) async throws -> AsrManager {
        let directory = choice.directory
        func model(_ file: String, _ units: MLComputeUnits) async throws -> MLModel {
            let configuration = MLModelConfiguration()
            #if targetEnvironment(simulator)
            configuration.computeUnits = .cpuOnly
            #else
            configuration.computeUnits = units
            #endif
            return try await MLModel.load(contentsOf: directory.appendingPathComponent(file), configuration: configuration)
        }

        let version = choice.version
        let vocabulary = try Self.vocabulary(at: directory.appendingPathComponent(ModelNames.ASR.vocabularyFile))
        // One at a time, to keep the peak low. The compact model has its encoder inside the preprocessor.
        let preprocessor = try await model(ModelNames.ASR.preprocessorFile,
                                           version.hasFusedEncoder ? .cpuAndNeuralEngine : .cpuOnly)
        let encoder = version.hasFusedEncoder ? nil : try await model(ModelNames.ASR.encoderFile, .cpuAndNeuralEngine)
        let decoder = try await model(ModelNames.ASR.decoderFile, .cpuAndNeuralEngine)
        let joint = try await model(choice == .multilingual ? ModelNames.ASR.jointV3File : ModelNames.ASR.jointFile,
                                    .cpuAndNeuralEngine)
        let models = AsrModels(encoder: encoder, preprocessor: preprocessor, decoder: decoder, joint: joint,
                               configuration: AsrModels.defaultConfiguration(), vocabulary: vocabulary, version: version)
        // Long recordings are split; one piece at a time keeps memory flat.
        return AsrManager(config: ASRConfig(parallelChunkConcurrency: 1), models: models)
    }

    /// A list for the compact model, an ID-to-token dictionary for v3.
    nonisolated private static func vocabulary(at url: URL) throws -> [Int: String] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        if let list = json as? [String] {
            return Dictionary(uniqueKeysWithValues: list.enumerated().map { ($0.offset, $0.element) })
        }
        guard let table = json as? [String: String] else { throw PhoneSpeechModelError.damaged }
        return Dictionary(uniqueKeysWithValues: table.compactMap { key, token in Int(key).map { ($0, token) } })
    }
}

extension PhoneModel {
    var version: AsrModelVersion { self == .compact ? .tdtCtc110m : .v3 }
    fileprivate var repo: Repo { self == .compact ? .parakeetTdtCtc110m : .parakeetV3 }
    var directory: URL {
        SharedStore.modelsDirectory.appendingPathComponent(repo.folderName, isDirectory: true)
    }
}

enum ProcessMemory {
    static var usedMB: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    static var leftMB: Int { os_proc_available_memory() / 1_048_576 }
}
