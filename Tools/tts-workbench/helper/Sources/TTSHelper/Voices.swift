import FluidAudio
import Foundation

/// One loaded model that turns text into PCM. Options use the same flag names
/// as the workbench catalog, so a request carries the catalog's values as-is.
protocol Voice {
    func synthesize(_ text: String) async throws -> (samples: [Float], sampleRate: Int)
    func unload() async
}

enum VoiceError: LocalizedError {
    case unsupported(String)
    case badOption(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let model): return "The helper doesn't run \(model)"
        case .badOption(let message): return message
        }
    }
}

typealias Options = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func string(_ flag: String) -> String? {
        if let value = self[flag] as? String, !value.isEmpty { return value }
        if let value = self[flag] as? NSNumber { return value.stringValue }
        return nil
    }

    func number(_ flag: String) -> Double? {
        if let value = self[flag] as? NSNumber { return value.doubleValue }
        if let value = self[flag] as? String { return Double(value) }
        return nil
    }

    func flag(_ flag: String) -> Bool { (self[flag] as? Bool) ?? false }
}

/// Models the helper supports, keyed by catalog id.
func makeVoice(model: String, options: Options) async throws -> Voice {
    switch model {
    case "kokoro-ane": return try await KokoroVoice(options: options)
    case "supertonic3": return try await SupertonicVoice(options: options)
    case "chatterbox-nano": return try await NanoVoice(options: options)
    default: throw VoiceError.unsupported(model)
    }
}

final class KokoroVoice: Voice {
    private let manager: KokoroAneManager
    private let voice: String

    init(options: Options) async throws {
        voice = options.string("--voice") ?? "af_heart"
        let versionName = options.string("--kokoro-version") ?? "legacy"
        guard let version = KokoroAneVersion(rawValue: versionName) else {
            throw VoiceError.badOption("Unknown Kokoro version \(versionName)")
        }
        manager = KokoroAneManager(variant: .english, defaultVoice: voice, version: version)
        try await manager.initialize()
    }

    func synthesize(_ text: String) async throws -> (samples: [Float], sampleRate: Int) {
        let result = try await manager.synthesizeDetailed(text: text, voice: voice, speed: 1.0)
        return (result.samples, result.sampleRate)
    }

    func unload() async { await manager.cleanup() }
}

final class SupertonicVoice: Voice {
    private let manager: Supertonic3Manager
    private let style: Supertonic3VoiceStyle
    private let language: String
    private let totalSteps: Int
    private let speed: Float

    init(options: Options) async throws {
        language = options.string("--lang") ?? "en"
        totalSteps = Int(options.number("--total-steps") ?? Double(Supertonic3Constants.defaultTotalSteps))
        speed = Float(options.number("--speed") ?? Double(Supertonic3Constants.defaultSpeed))
        manager = Supertonic3Manager()
        try await manager.initialize()
        let voice = Supertonic3Voice(name: options.string("--voice") ?? "M1") ?? .default
        style = try await Supertonic3ResourceDownloader.loadVoiceStyle(voice)
    }

    func synthesize(_ text: String) async throws -> (samples: [Float], sampleRate: Int) {
        let result = try await manager.synthesize(
            text: text, language: language, style: style, totalSteps: totalSteps, speed: speed)
        return (result.samples, Supertonic3Constants.sampleRate)
    }

    func unload() async { await manager.cleanup() }
}

final class NanoVoice: Voice {
    private let manager: ChatterboxNanoManager
    private let seed: UInt64

    init(options: Options) async throws {
        seed = UInt64(options.number("--seed") ?? 42)
        manager = ChatterboxNanoManager(outputCapacity: options.flag("--extended-output") ? .extended : .standard)
        try await manager.initialize()
    }

    func synthesize(_ text: String) async throws -> (samples: [Float], sampleRate: Int) {
        let audio = try await manager.synthesize(text: text, seed: seed)
        return (audio.samples, audio.sampleRate)
    }

    func unload() async {}   // Nano frees its models when the manager is released
}
