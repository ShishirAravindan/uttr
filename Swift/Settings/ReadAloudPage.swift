import SwiftUI

struct ReadAloudPage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var voices: ReadAloudVoices
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsPageScaffold {
            SectionBlock {
                SettingsCard(scheme: scheme) {
                    ShortcutRow(action: .readAloud, model: model, settings: settings)
                    RowDivider(scheme: scheme)
                    voiceRows
                    RowDivider(scheme: scheme)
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
        .onAppear { voices.refresh() }
    }

    @ViewBuilder
    private var voiceRows: some View {
        SettingRow(label: "Model", scheme: scheme) {
            if case .expressive(let model) = settings.readAloudVoice {
                let status = voiceStatus(model)
                StatusDot(state: status.0, description: status.1)
            }
            Picker("Model", selection: Binding(
                get: { settings.readAloudVoice },
                set: { settings.updateReadAloudVoice($0) }
            )) {
                ForEach(ReadAloudVoice.all) { voice in
                    Text(voice.title).tag(voice)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
        if case .expressive(let model) = settings.readAloudVoice, needsDownloadRow(model) {
            RowDivider(scheme: scheme)
            SettingRow(label: "Model download", scheme: scheme) {
                voiceDownloadControls(model)
            }
        }
    }

    private func needsDownloadRow(_ model: ExpressiveSpeechModel) -> Bool {
        voices.status(for: model) != .downloaded || voices.preparationErrors[model] != nil
    }

    private func voiceStatus(_ model: ExpressiveSpeechModel) -> (StatusDot.State, String) {
        switch voices.status(for: model) {
        case .missing: return (.idle, "Not downloaded")
        case .downloading: return (.busy, "Downloading")
        case .cancelling: return (.busy, "Cancelling…")
        case .failed: return (.bad, "Download failed")
        case .downloaded:
            if let error = voices.preparationErrors[model] { return (.bad, error) }
            let size = voices.storedVoices.first { $0.model == model }
                .map { " · " + ByteCountFormatter.string(fromByteCount: $0.allocatedBytes, countStyle: .file) } ?? ""
            return voices.loadedModel == model
                ? (.ok, "Downloaded\(size) · loaded") : (.idle, "Downloaded\(size) · not loaded")
        }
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
                    .frame(width: 140)
                    .accessibilityLabel("Model download progress")
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Preparing model download")
            }
            Button("Cancel") { voices.cancelDownload(model) }
        case .cancelling:
            Text("Cancelling…").foregroundStyle(.secondary)
        case .downloaded:
            // Without an error the row is hidden; the status dot says it's downloaded.
            if let error = voices.preparationErrors[model] {
                Text(error).font(.system(size: 12)).foregroundStyle(.secondary)
                Button("Retry on Next Read") { voices.retryPreparation(model) }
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
