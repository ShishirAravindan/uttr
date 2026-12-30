import SwiftUI

struct AdvancedPage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var voices: ReadAloudVoices
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsPageScaffold {
            SectionBlock(label: "Instruct endpoint") {
                SettingsCard(scheme: scheme) {
                    ServerAddressRow(
                        current: settings.cleanupBaseURL ?? "",
                        draft: $model.serverDraft,
                        error: $model.serverError,
                        scheme: scheme
                    ) {
                        try settings.updateCleanupBaseURL($0)
                    }
                }
            }
            VoiceStorageSection(settings: settings, voices: voices)
            DeveloperSection(settings: settings)
            ResetSection(settings: settings)
        }
        .onAppear { voices.refresh() }
    }
}

private struct VoiceStorageSection: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var voices: ReadAloudVoices
    @State private var removingModel: ExpressiveSpeechModel?
    @State private var showRemoveModel = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Model storage") {
            SettingsCard(scheme: scheme) {
                SpeechModelStorageRow(settings: settings)
                RowDivider(scheme: scheme)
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
        let loaded = voices.loadedModel == model
        let dot: (StatusDot.State, String) = loaded ? (.ok, "Loaded")
            : entry.downloaded ? (.idle, "Not loaded") : (.busy, "Incomplete")
        return HStack(spacing: 10) {
            StatusDot(state: dot.0, description: dot.1)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                    .font(.system(size: 13))
                    .foregroundColor(.textPrimary(for: scheme))
                Text(entry.downloaded ? "\(size) on disk" : "\(size) on disk · Incomplete")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundColor(.textTertiary(for: scheme))
                    .help("Space reported for this model folder and its cache. Shared downloads are separate.")
            }
            Spacer()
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
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }
}

private struct SpeechModelStorageRow: View {
    @ObservedObject var settings: SettingsManager
    @State private var stored: Stored?
    @Environment(\.colorScheme) private var scheme

    private struct Stored {
        let name: String
        let directory: URL
        /// `nil` when the model isn't downloaded.
        let bytes: Int64?
    }

    /// Changes whenever the files on disk may have.
    private struct Measurement: Equatable {
        let provider: String
        let stage: Int
    }

    /// Ignores the percentage, so a download isn't measured at every step.
    private var stage: Int {
        switch settings.speechModelStatus {
        case .loading: return 0
        case .downloading: return 1
        case .ready: return 2
        case .failed: return 3
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(state: dot.0, description: dot.1)
            VStack(alignment: .leading, spacing: 2) {
                Text(stored?.name ?? "Speech model")
                    .font(.system(size: 13))
                    .foregroundColor(.textPrimary(for: scheme))
                if let stored {
                    Text(stored.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + " on disk" }
                         ?? "Not downloaded")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundColor(.textTertiary(for: scheme))
                }
            }
            Spacer()
            if let stored, stored.bytes != nil {
                SettingsActionButton(icon: "folder", label: "Reveal \(stored.name) in Finder", scheme: scheme) {
                    NSWorkspace.shared.activateFileViewerSelecting([stored.directory])
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .task(id: Measurement(provider: settings.transcriptionProviderID, stage: stage)) {
            let id = settings.transcriptionProviderID
            let measured = await Task.detached { Self.measure(id) }.value
            if !Task.isCancelled { stored = measured }
        }
    }

    private var dot: (StatusDot.State, String) {
        if settings.speechModelStatus == .ready { return (.ok, "Loaded") }
        return (.idle, "Not loaded")
    }

    private nonisolated static func measure(_ providerID: String) -> Stored {
        let provider = TranscriptionProviderFactory.make(id: providerID)
        return Stored(
            name: provider.shortName,
            directory: provider.modelDirectory,
            bytes: provider.isDownloaded ? DirectorySize.allocatedBytes(at: provider.modelDirectory) : nil
        )
    }
}

private struct DeveloperSection: View {
    @ObservedObject var settings: SettingsManager
    @State private var settingsFileOpenFailed = false
    @State private var logsMessage = ""
    @State private var showLogsMessage = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Developer") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: "settings", scheme: scheme) {
                    SettingsActionButton(icon: "arrow.up.forward.square", label: "Open in editor", scheme: scheme) {
                        guard let url = existingSettingsFile() else { return }
                        settingsFileOpenFailed = !NSWorkspace.shared.open(url)
                    }
                    SettingsActionButton(icon: "folder", label: "Show in Finder", scheme: scheme) {
                        guard let url = existingSettingsFile() else { return }
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .help(settings.configFileURL.path)
                .alert("Couldn’t open settings.yaml", isPresented: $settingsFileOpenFailed) {
                    Button("OK", role: .cancel) {}
                }
                RowDivider(scheme: scheme)
                SettingRow(label: "logs", scheme: scheme) {
                    SettingsActionButton(icon: "arrow.up.forward.square", label: "Open in Console", scheme: scheme) {
                        openLogsInConsole()
                    }
                    SettingsActionButton(icon: "folder", label: "Show in Finder", scheme: scheme) {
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

    private func existingSettingsFile() -> URL? {
        let url = settings.configFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            settingsFileOpenFailed = true
            return nil
        }
        return url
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

private struct ResetSection: View {
    @ObservedObject var settings: SettingsManager
    @State private var showReset = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Danger zone") {
            SettingsCard(scheme: scheme) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reset uttr")
                            .font(.system(size: 13))
                            .foregroundColor(.textPrimary(for: scheme))
                        Text("Restores default settings and shortcuts. This can’t be undone.")
                            .font(.system(size: 11))
                            .foregroundColor(.textTertiary(for: scheme))
                    }
                    Spacer()
                    Button(role: .destructive) {
                        showReset = true
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .foregroundStyle(.red)
                    }
                    .help("Reset settings")
                    .accessibilityLabel("Reset settings")
                    .alert("Reset uttr?", isPresented: $showReset) {
                        Button("Cancel", role: .cancel) {}
                        Button("Reset", role: .destructive) { settings.resetToDefaults() }
                    } message: {
                        Text("Settings and shortcuts go back to their defaults. History beyond the most recent \(HistoryManager.defaultMaxEntries) entries is deleted, along with its recordings. This can’t be undone.")
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
            }
        }
    }
}

/// Applies on Return or when the field loses focus. A rejected address stays in the field, unsaved.
private struct ServerAddressRow: View {
    let current: String
    @Binding var draft: String
    @Binding var error: String?
    let scheme: ColorScheme
    let onCommit: (String) throws -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Local server")
                    .font(.system(size: 13))
                    .foregroundColor(.textPrimary(for: scheme))
                Text("OpenAI-compatible, like LM Studio or Ollama")
                    .font(.system(size: 11))
                    .foregroundColor(.textTertiary(for: scheme))
            }
            TextField("", text: $draft, prompt: Text(verbatim: "http://localhost:1234/v1"))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($isFocused)
                .onSubmit(commit)
                .accessibilityLabel("Local server address")
            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundColor(Color(nsColor: .systemOrange))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .onDisappear(perform: commit)
        .onChange(of: draft) { error = nil }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    private func commit() {
        guard draft != current else { return }
        do {
            try onCommit(draft)
            draft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
