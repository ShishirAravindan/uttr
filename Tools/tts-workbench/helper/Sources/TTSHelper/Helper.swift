import Foundation

/// Reads one JSON request per line on stdin and writes one JSON response per
/// line on stdout. Logs go to stderr. One model stays loaded until another is
/// asked for, so repeated requests measure warm synthesis.
///
/// Requests:
///   {"id": 1, "op": "ping"}
///   {"id": 2, "op": "synthesize", "model": "kokoro-ane", "options": {...},
///    "chunks": ["First sentence.", "Second one."], "output": "/path/out.wav"}
///   {"id": 3, "op": "unload"}
@main
struct Helper {
    static var loaded: (key: String, voice: Voice)?

    static func main() async {
        while let line = readLine() {
            guard let data = line.data(using: .utf8),
                  let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                respond(["ok": false, "error": "Invalid request"])
                continue
            }
            var response: [String: Any]
            do {
                response = try await handle(request)
                response["ok"] = true
            } catch {
                response = ["ok": false, "error": error.localizedDescription]
            }
            response["id"] = request["id"] ?? NSNull()
            respond(response)
        }
        if let loaded { await loaded.voice.unload() }
    }

    static func handle(_ request: [String: Any]) async throws -> [String: Any] {
        switch request["op"] as? String {
        case "ping":
            return ["footprintBytes": physicalFootprint()]
        case "unload":
            if let loaded { await loaded.voice.unload() }
            loaded = nil
            return ["footprintBytes": physicalFootprint()]
        case "synthesize":
            return try await synthesize(request)
        default:
            throw VoiceError.badOption("Unknown op")
        }
    }

    static func synthesize(_ request: [String: Any]) async throws -> [String: Any] {
        guard let model = request["model"] as? String,
              let chunks = request["chunks"] as? [String], !chunks.isEmpty else {
            throw VoiceError.badOption("synthesize needs a model and chunks")
        }
        let options = request["options"] as? Options ?? [:]
        var result: [String: Any] = [:]

        // A different model, or different settings, means a fresh load.
        let key = model + " " + String(describing: options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
        if loaded?.key != key {
            if let loaded { await loaded.voice.unload() }
            loaded = nil
            let before = physicalFootprint()
            let started = DispatchTime.now()
            let voice = try await makeVoice(model: model, options: options)
            result["loadSeconds"] = seconds(since: started)
            result["loadedFootprintBytes"] = physicalFootprint()
            result["footprintBeforeLoadBytes"] = before
            loaded = (key, voice)
        }
        guard let voice = loaded?.voice else { throw VoiceError.unsupported(model) }

        let sampler = FootprintSampler()
        sampler.start()
        var timings: [[String: Any]] = []
        var allSamples: [Float] = []
        var sampleRate = 24_000
        for chunk in chunks {
            let started = DispatchTime.now()
            let (samples, rate) = try await voice.synthesize(chunk)
            let elapsed = seconds(since: started)
            sampleRate = rate
            allSamples += samples
            timings.append(["chars": chunk.count, "text": chunk, "synthSeconds": elapsed,
                            "audioSeconds": Double(samples.count) / Double(rate)])
        }
        result["peakFootprintBytes"] = sampler.stop()
        result["footprintBytes"] = physicalFootprint()
        result["chunks"] = timings
        result["sampleRate"] = sampleRate
        if let output = request["output"] as? String {
            try wavData(allSamples, sampleRate: sampleRate).write(to: URL(fileURLWithPath: output))
            result["output"] = output
        }
        return result
    }

    static func seconds(since start: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
    }

    static func respond(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)   // unbuffered, so the server sees each line at once
    }
}
