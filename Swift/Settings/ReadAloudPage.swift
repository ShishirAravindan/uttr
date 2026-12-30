import SwiftUI

struct VoiceSection: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var voices: ReadAloudVoices
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Text to Speech") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: "Voice", scheme: scheme) {
                    Picker("Voice", selection: Binding(
                        get: { settings.readAloudVoice },
                        set: { settings.updateReadAloudVoice($0) }
                    )) {
                        ForEach(ReadAloudVoice.all) { voice in
                            Text(voice.title).tag(voice)
                        }
                    }
                    .labelsHidden()
                }
                if case .expressive(let model) = settings.readAloudVoice {
                    RowDivider(scheme: scheme)
                    SettingRow(label: "Model download", scheme: scheme) {
                        voiceDownloadControls(model)
                    }
                }
            }
        }
        .onAppear { voices.refresh() }
    }

    @ViewBuilder
    private func voiceDownloadControls(_ model: ExpressiveSpeechModel) -> some View {
        switch voices.status(for: model) {
        case .missing:
            let size = ByteCountFormatter.string(fromByteCount: model.estimatedDownloadBytes, countStyle: .file)
            Label("About \(size)", systemImage: "arrow.down.circle")
                .foregroundStyle(.secondary)
                .help("Estimated download for an empty cache. Existing files may reduce the transfer.")
            Button("Download") { voices.download(model) }
                .disabled(voices.hasActiveDownload || voices.removing != nil)
        case .downloading(let fraction):
            if let fraction {
                ProgressView(value: fraction)
                    .accessibilityLabel("Model download progress")
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Preparing model download")
            }
            Button("Cancel") { voices.cancelDownload(model) }
        case .cancelling:
            Text("Cancelling…").foregroundStyle(.secondary)
        case .downloaded:
            if let error = voices.preparationErrors[model] {
                Text(error).font(.system(size: 12)).foregroundStyle(.secondary)
                Button("Retry on Next Read") { voices.retryPreparation(model) }
            } else {
                Text("Downloaded").foregroundStyle(.secondary)
            }
        case .failed(let message):
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Retry") { voices.download(model) }
                .disabled(voices.hasActiveDownload || voices.removing != nil)
        }
    }
}

struct PlaybackSpeedSection: View {
    @ObservedObject var settings: SettingsManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Read Aloud") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: "Playback speed", scheme: scheme) {
                    Stepper(
                        value: Binding(
                            get: { settings.readAloudSettings.playbackRate },
                            set: { settings.updateReadAloudPlaybackRate($0) }
                        ),
                        in: ReadAloudSettings.playbackRateRange,
                        step: 0.05
                    ) {
                        Text(settings.readAloudSettings.playbackRate.formatted(
                            .number.precision(.fractionLength(0...2))
                        ) + "×")
                        .monospacedDigit()
                        .foregroundStyle(Color.textSecondary(for: scheme))
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Playback speed")
                    .accessibilityValue(settings.readAloudSettings.playbackRate.formatted(.percent))
                }
            }
        }
    }
}
