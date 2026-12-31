#if DEBUG
import AVFoundation
import SwiftUI

/// Launch arguments for checking the app in the Simulator, which has no microphone:
/// `-keyboards <n>` draws the keyboard in each state from the nth, `-transcribe <file>` runs
/// the real model and quits.
enum DebugLaunch {
    @MainActor static var requested: AnyView? {
        let arguments = ProcessInfo.processInfo.arguments
        func value(after name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.count > $0 + 1 ? arguments[$0 + 1] : nil }
        }
        if let first = value(after: "-keyboards") { return AnyView(KeyboardGallery(first: Int(first) ?? 0)) }
        if let path = value(after: "-transcribe") { return AnyView(TranscriptionCheck(file: URL(fileURLWithPath: path))) }
        return nil
    }
}

private struct KeyboardGallery: View {
    let first: Int
    private static let phases: [DictationSession.Phase] = [
        .rest, .listening, .transcribing, .delivered, .loading, .failed("Didn’t hear anything"),
        .blocked("Turn on Allow Full Access: Settings → Apps → uttr → Keyboards")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(Array(Self.phases.enumerated()).dropFirst(first), id: \.offset) { index, phase in
                    KeyboardView(phase: phase, model: Self.model(index), keys: KeyboardKeys(), onPress: {})
                        .frame(height: 260)
                        .background(.regularMaterial)
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private static func model(_ index: Int) -> KeyboardModel {
        let model = KeyboardModel()
        model.showsGlobe = true
        if index > 0 {
            model.lastResult = TranscriptionEntry(text: "Let’s move the review to Thursday, and I’ll bring the numbers.")
            model.openedAt = Date().addingTimeInterval(190)
            model.returnKey = .send
        }
        return model
    }
}

private struct TranscriptionCheck: View {
    let file: URL
    @State private var result = "Running"

    var body: some View {
        Text(result).padding().task {
            do {
                let choice = SharedStore.model
                if !SharedStore.isDownloaded(choice) { try await PhoneSpeechModel.download(choice) { _ in } }
                let model = PhoneSpeechModel(choice)
                try await model.prepare()
                result = try await model.transcribe(Self.pcm(file))
                print("UTTR-CHECK load \(model.loadSeconds ?? 0) transcribe \(model.transcribeSeconds ?? 0) memory \(ProcessMemory.usedMB) MB")
            } catch {
                result = "Failed: \(error)"
            }
            print("UTTR-CHECK result: \(result)")
            exit(0)
        }
    }

    private static func pcm(_ url: URL) throws -> Data {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2)
    }
}
#endif
