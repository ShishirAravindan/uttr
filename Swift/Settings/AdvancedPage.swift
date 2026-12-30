import SwiftUI

struct VoiceStorageSection: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var voices: ReadAloudVoices
    @State private var removingModel: ExpressiveSpeechModel?
    @State private var showRemoveModel = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Voice Model Storage") {
            SettingsCard(scheme: scheme) {
                if voices.storedVoices.isEmpty {
                    SettingRow(label: "Downloaded voices", scheme: scheme) {
                        Text("None").foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(voices.storedVoices.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { RowDivider(scheme: scheme) }
                    voiceStorageRow(entry)
                }
                if let message = voices.storageMessage {
                    RowDivider(scheme: scheme)
                    SettingRow(label: "Storage", scheme: scheme) {
                        Text(message).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .alert("Remove voice model?", isPresented: $showRemoveModel, presenting: removingModel) { model in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                voices.remove(model) {
                    if settings.readAloudVoice == .expressive(model) {
                        settings.updateReadAloudVoice(.system)
                    }
                }
            }
        } message: { model in
            Text("Remove the downloaded files for \(model.name) from this Mac?")
        }
    }

    private func voiceStorageRow(_ entry: VoiceModelFiles.StoredVoice) -> some View {
        let model = entry.model
        let size = ByteCountFormatter.string(fromByteCount: entry.allocatedBytes, countStyle: .file)
        let state = voices.loadedModel == model ? "In memory" : (entry.downloaded ? "Unloaded" : "Incomplete")
        return SettingRow(label: model.name, scheme: scheme) {
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(size) on disk")
                    .monospacedDigit()
                    .help("Space reported for this model folder and its cache. Shared downloads are separate.")
                Text(state)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            SettingsActionButton(icon: "folder", label: "Reveal \(model.name) in Finder", scheme: scheme) {
                if let directory = voices.revealDirectory(for: model) {
                    NSWorkspace.shared.activateFileViewerSelecting([directory])
                }
            }
            .disabled(voices.removing == model)
            SettingsActionButton(icon: "trash", label: "Remove \(model.name)", scheme: scheme) {
                removingModel = model
                showRemoveModel = true
            }
            .disabled(!voices.canRemove(model))
        }
    }
}

struct DeveloperSection: View {
    @ObservedObject var settings: SettingsManager
    @State private var settingsFileOpenFailed = false
    @State private var logsMessage = ""
    @State private var showLogsMessage = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Developer Mode") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: settings.configFileURL.lastPathComponent, scheme: scheme) {
                    Button("Open") {
                        let url = settings.configFileURL
                        let exists = FileManager.default.fileExists(atPath: url.path)
                        settingsFileOpenFailed = !exists || !NSWorkspace.shared.open(url)
                    }
                    .help(settings.configFileURL.path)
                    .accessibilityLabel("Open settings.yaml")
                    .alert("Couldn’t open settings.yaml", isPresented: $settingsFileOpenFailed) {
                        Button("OK", role: .cancel) {}
                    }
                }
                RowDivider(scheme: scheme)
                SettingRow(label: "logs", scheme: scheme) {
                    HStack(spacing: 8) {
                        Button("Open in Console") { openLogsInConsole() }
                        Button("Show in Finder") {
                            guard let url = existingLogFile() else { return }
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                    .help(LogWriter.shared.fileURL.path)
                    .alert("Couldn’t open logs", isPresented: $showLogsMessage) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(logsMessage)
                    }
                }
            }
        }
    }

    private func existingLogFile() -> URL? {
        let url = LogWriter.shared.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            reportLogsProblem("There’s no log file yet. uttr creates one the next time it launches.")
            return nil
        }
        return url
    }

    private func openLogsInConsole() {
        guard let url = existingLogFile() else { return }
        guard let console = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Console") else {
            reportLogsProblem("Console wasn’t found on this Mac.")
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: console, configuration: .init()) { _, error in
            guard let error else { return }
            let message = error.localizedDescription
            Task { @MainActor in reportLogsProblem(message) }
        }
    }

    private func reportLogsProblem(_ message: String) {
        logsMessage = message
        showLogsMessage = true
    }
}

struct ResetSection: View {
    @ObservedObject var settings: SettingsManager
    let hotkeyRecorder: HotkeyRecorder
    @State private var showReset = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Reset") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: "Reset uttr", scheme: scheme) {
                    Button("Reset…", role: .destructive) {
                        // Shortcut capture would swallow the alert's keys.
                        hotkeyRecorder.stopRecording()
                        showReset = true
                    }
                    .accessibilityLabel("Reset uttr")
                    .alert("Reset uttr?", isPresented: $showReset) {
                        Button("Cancel", role: .cancel) {}
                        Button("Reset", role: .destructive) { settings.resetToDefaults() }
                    } message: {
                        Text("Settings and shortcuts go back to their defaults. History beyond the most recent \(HistoryManager.defaultMaxEntries) entries is deleted, along with its recordings. This can’t be undone.")
                    }
                }
            }
        }
    }
}
