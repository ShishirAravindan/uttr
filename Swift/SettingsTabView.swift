import SwiftUI

struct SettingsTabView: View {
    #if !DEBUG
    @ObservedObject private var updates = AppUpdates.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    @ObservedObject var settings: SettingsManager
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var voices: ReadAloudVoices
    @StateObject private var hotkeyRecorder = HotkeyRecorder()
    @State private var capturingAction: HotkeyAction?
    @State private var shortcutConflict: (action: HotkeyAction, message: String)?
    @State private var promptDraft = ""
    @State private var cleanupModels: [String] = []
    @State private var cleanupDiscoveryMessage: String?
    @State private var cleanupLoading = false
    @State private var cleanupRefreshID = 0
    @State private var cleanupDiscoveryTask: Task<Void, Never>?
    @State private var settingsFileOpenFailed = false
    @State private var logsMessage = ""
    @State private var showLogsMessage = false
    @State private var showReset = false
    @State private var removingModel: ExpressiveSpeechModel?
    @State private var showRemoveModel = false
    @State private var showAcknowledgements = false
    @StateObject private var audioDevices = AudioDeviceManager()
    @Environment(\.colorScheme) var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Color.windowBackground(for: scheme).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    permissionsSection
                    audioSection
                    transcriptionSection
                    voiceSection
                    voiceStorageSection
                    shortcutsSection
                    readAloudSection
                    historySection
                    cleanupSection
                    developerModeSection
                    resetSection
                    aboutSection
                }
                .padding(.top, 24)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
        }
        .onAppear {
            permissions.refresh()
            voices.refresh()
            promptDraft = settings.cleanupPrompt
            refreshCleanupModels()
        }
        .onDisappear {
            hotkeyRecorder.stopRecording()
            cleanupRefreshID += 1
            cleanupDiscoveryTask?.cancel()
            cleanupDiscoveryTask = nil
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
        .onChange(of: settings.cleanupBaseURL) {
            cleanupModels = []
            refreshCleanupModels()
        }
        .onChange(of: settings.resetCount) {
            promptDraft = settings.cleanupPrompt
            shortcutConflict = nil
            refreshCleanupModels()
        }
        .onChange(of: hotkeyRecorder.isRecordingComplete) { _, complete in
            guard complete, let action = capturingAction else { return }
            let (keyCode, modifiers) = hotkeyRecorder.getHotkeyConfiguration()
            let hotkey = HotkeyConfig(keyCode: keyCode, modifiers: modifiers)
            if let other = settings.action(using: hotkey, otherThan: action) {
                shortcutConflict = (action, "\(settings.displayString(for: hotkey)) is already the \(other.title.lowercased()) shortcut.")
            } else {
                settings.updateHotkey(hotkey, for: action)
                NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
            }
            hotkeyRecorder.stopRecording()
        }
    }

    // MARK: - Sections

    private var permissionsSection: some View {
        SectionBlock(label: "Permissions") {
            SettingsCard(scheme: scheme) {
                PermissionRow(permission: .microphone, permissions: permissions, scheme: scheme)
                RowDivider(scheme: scheme)
                PermissionRow(permission: .accessibility, permissions: permissions, scheme: scheme)
            }
        }
    }

    private var audioSection: some View {
        SectionBlock(label: "Audio") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: "Input device", scheme: scheme) {
                    InputDeviceMenu(
                        selection: settings.inputDeviceUID,
                        devices: audioDevices.inputDevices,
                        systemDefaultName: audioDevices.systemDefaultInputName,
                        scheme: scheme
                    ) {
                        settings.updateInputDevice($0)
                    }
                }
            }
        }
    }

    private var voiceSection: some View {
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

    private var voiceStorageSection: some View {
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

    private var transcriptionSection: some View {
        SectionBlock(label: "Transcription") {
            SettingsCard(scheme: scheme) {
                SettingRow(label: "Provider", scheme: scheme) {
                    ProviderMenu(selection: $settings.transcriptionProviderID, scheme: scheme) {
                        settings.updateTranscriptionProvider($0)
                    }
                }
                RowDivider(scheme: scheme)
                SettingRow(label: "Model status", scheme: scheme) {
                    Text(settings.providerStatus)
                        .font(.system(size: 12))
                        .foregroundColor(.textSecondary(for: scheme))
                }
            }
        }
    }

    private var shortcutsSection: some View {
        SectionBlock(label: "Shortcuts") {
            SettingsCard(scheme: scheme) {
                ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { index, action in
                    if index > 0 { RowDivider(scheme: scheme) }
                    shortcutRow(for: action)
                }
            }
        }
    }

    private var readAloudSection: some View {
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

    private func shortcutRow(for action: HotkeyAction) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            shortcutControls(for: action)
            if let conflict = shortcutConflict, conflict.action == action {
                Text(conflict.message)
                    .font(.system(size: 11))
                    .foregroundColor(Color(nsColor: .systemOrange))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .padding(.top, -4)
            }
        }
    }

    private func shortcutControls(for action: HotkeyAction) -> some View {
        SettingRow(label: action.title, scheme: scheme) {
            if hotkeyRecorder.isRecording && capturingAction == action {
                Text("Press your shortcut…")
                    .font(.system(size: 13))
                    .foregroundColor(.textTertiary(for: scheme))
            } else {
                HStack(spacing: 6) {
                    KeycapsView(hotkey: settings.displayString(for: settings.hotkey(for: action)), scheme: scheme)
                    SettingsActionButton(
                        icon: "pencil",
                        label: "Change \(action.title.lowercased()) shortcut",
                        scheme: scheme
                    ) {
                        capturingAction = action
                        shortcutConflict = nil
                        hotkeyRecorder.startRecording()
                    }
                }
            }
        }
    }

    private func refreshCleanupModels() {
        cleanupDiscoveryTask?.cancel()
        cleanupRefreshID += 1
        if settings.cleanupBaseURL == nil && settings.cleanupModel == nil {
            cleanupModels = []
            cleanupDiscoveryMessage = nil
            cleanupLoading = false
            return
        }
        let requestID = cleanupRefreshID
        cleanupLoading = true
        cleanupDiscoveryMessage = nil
        cleanupDiscoveryTask = Task {
            do {
                let models = try await LocalCleanupClient(baseURL: settings.cleanupBaseURL).models()
                guard requestID == cleanupRefreshID else { return }
                cleanupModels = models
                cleanupDiscoveryMessage = models.isEmpty ? "No chat models available. Load a model and refresh." : nil
            } catch {
                guard requestID == cleanupRefreshID else { return }
                cleanupModels = []
                cleanupDiscoveryMessage = (error as? LocalCleanupError)?.message ?? "Could not load models from the cleanup server."
            }
            cleanupLoading = false
        }
    }

    private var cleanupSection: some View {
        SectionBlock(label: "Cleanup") {
            SettingsCard(scheme: scheme) {
                Toggle(isOn: Binding(
                    get: { settings.cleanDictation },
                    set: { settings.updateCleanDictation($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clean up dictation")
                            .font(.system(size: 13))
                            .foregroundColor(.textPrimary(for: scheme))
                        Text("After \(settings.getHotkeyDisplayString()) transcribes, clean the text with the prompt below before pasting. Apple cleanup falls back to the original transcript. Local cleanup errors leave the transcript in history without pasting.")
                            .font(.system(size: 11))
                            .foregroundColor(.textTertiary(for: scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                RowDivider(scheme: scheme)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Model")
                        Picker("Model", selection: Binding(get: { settings.cleanupModel ?? "" }, set: { settings.updateCleanupModel($0.isEmpty ? nil : $0) })) {
                            Text("Apple Intelligence").tag("")
                            if let selected = settings.cleanupModel, !cleanupModels.contains(selected) {
                                Text("\(selected) (unavailable)").tag(selected)
                            }
                            ForEach(cleanupModels, id: \.self) { model in Text(model).tag(model) }
                        }
                        .labelsHidden()
                        if settings.cleanupBaseURL != nil || settings.cleanupModel != nil {
                            Button("Refresh") { refreshCleanupModels() }.disabled(cleanupLoading)
                        }
                    }
                    if cleanupLoading { Text("Loading models…").font(.system(size: 11)) }
                    else if let message = cleanupDiscoveryMessage { Text(message).font(.system(size: 11)).foregroundColor(.textSecondary(for: scheme)) }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                RowDivider(scheme: scheme)

                ServerAddressRow(current: settings.cleanupBaseURL ?? "", resetCount: settings.resetCount, scheme: scheme) {
                    try settings.updateCleanupBaseURL($0)
                }
                RowDivider(scheme: scheme)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Cleanup prompt")
                        .font(.system(size: 13))
                        .foregroundColor(.textPrimary(for: scheme))
                    Text("Used by \(settings.displayString(for: settings.cleanupHotkey)) and by dictation cleanup.")
                        .font(.system(size: 11))
                        .foregroundColor(.textTertiary(for: scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    TextEditor(text: $promptDraft)
                        .font(.system(size: 12))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 140)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.pickerBackground(for: scheme))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .strokeBorder(Color.pickerBorder(for: scheme), lineWidth: 0.5)
                                )
                        )
                        .accessibilityLabel("Cleanup prompt")
                    HStack(spacing: 8) {
                        if settings.cleanupModel == nil && !CleanupBackendFactory.isModelAvailable {
                            Text("Cleanup needs Apple Intelligence on macOS 26 or later.")
                                .font(.system(size: 11))
                                .foregroundColor(.textSecondary(for: scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Button("Restore default") {
                            settings.updateCleanupPrompt(CleanupPrompt.standard)
                            promptDraft = settings.cleanupPrompt
                        }
                        .disabled(settings.customCleanupPrompt == nil && promptDraft == CleanupPrompt.standard)
                        Button("Save") {
                            settings.updateCleanupPrompt(promptDraft)
                            promptDraft = settings.cleanupPrompt
                        }
                        .disabled(promptDraft == settings.cleanupPrompt)
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
            }
        }
    }

    private var historySection: some View {
        SectionBlock(label: "History") {
            SettingsCard(scheme: scheme) {
                HistoryLimitRow(current: settings.historyMaxEntries, resetCount: settings.resetCount, scheme: scheme) {
                    settings.updateHistoryMaxEntries($0)
                }
            }
        }
    }

    private var developerModeSection: some View {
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

    private var resetSection: some View {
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

    private var aboutSection: some View {
        SectionBlock(label: "About") {
            SettingsCard(scheme: scheme) {
                HStack(spacing: 14) {
                    Text(appName)
                        .font(.system(size: 22, weight: .medium))
                        .tracking(-0.88)
                        .foregroundColor(.textPrimary(for: scheme))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(appVersion)")
                            .font(.system(size: 12))
                            .foregroundColor(.textSecondary(for: scheme))
                        HStack(spacing: 8) {
                            Link("GitHub ↗", destination: URL(string: "https://github.com/ShishirAravindan/uttr")!)
                                .accessibilityLabel("Open the uttr repository on GitHub")
                            Button("Acknowledgements") { showAcknowledgements = true }
                                .help("Open-source projects uttr is built on")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(.accentLink(for: scheme))
                        .buttonStyle(.plain)
                    }
                    #if !DEBUG
                    if updates.available {
                        Spacer(minLength: 0)
                        Button(action: updates.check) {
                            HStack(spacing: 5) {
                                ZStack {
                                    if updates.checking {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                    }
                                }
                                .frame(width: 14, height: 14)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: updates.checking)
                                Text(updates.checking ? "Checking…" : "Check for Updates…")
                            }
                        }
                        .controlSize(.small)
                        .disabled(!updates.canCheck)
                    }
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
                .padding(.horizontal, 16)
                #if !DEBUG
                if updates.available {
                    RowDivider(scheme: scheme)
                    Toggle(isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatically check for updates")
                                .font(.system(size: 13))
                                .foregroundColor(.textPrimary(for: scheme))
                            Text("Check GitHub periodically. You choose when to download and install.")
                                .font(.system(size: 11))
                                .foregroundColor(.textTertiary(for: scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                }
                #endif
            }
        }
        .sheet(isPresented: $showAcknowledgements) { AcknowledgementsView() }
    }

    // MARK: - Helpers

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "uttr"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

}

// MARK: - Section scaffold

private struct SectionBlock<Content: View>: View {
    let label: String
    let content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label.uppercased())
                .font(.system(size: 11))
                .tracking(0.44)
                .foregroundColor(.textTertiary(for: scheme))
                .padding(.leading, 4)
            content
        }
    }
}

// MARK: - Card

private struct SettingsCard<Content: View>: View {
    let scheme: ColorScheme
    let content: Content

    init(scheme: ColorScheme, @ViewBuilder content: () -> Content) {
        self.scheme = scheme
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.cardBackground(for: scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.cardBorder(for: scheme), lineWidth: 0.5)
                    )
            )
    }
}

// MARK: - Row

private struct SettingRow<Content: View>: View {
    let label: String
    var indent: CGFloat = 0
    let scheme: ColorScheme
    let content: Content

    init(label: String, indent: CGFloat = 0, scheme: ColorScheme, @ViewBuilder content: () -> Content) {
        self.label = label
        self.indent = indent
        self.scheme = scheme
        self.content = content()
    }

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.textPrimary(for: scheme))
                .padding(.leading, indent)
            Spacer()
            content
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }
}

private struct RowDivider: View {
    let scheme: ColorScheme
    var body: some View {
        Rectangle()
            .fill(Color.rowSeparator(for: scheme))
            .frame(height: 0.5)
    }
}

// MARK: - History limit row

/// Applies on Return or when the field loses focus, so typing "20" never trims to 2 on the way.
private struct HistoryLimitRow: View {
    let current: Int
    let resetCount: Int
    let scheme: ColorScheme
    let onCommit: (Int) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private static let largeHistory = 50

    private var parsed: Int? {
        guard let value = Int(draft.trimmingCharacters(in: .whitespaces)), value >= 1 else { return nil }
        return value
    }

    private var note: (text: String, isWarning: Bool)? {
        guard let value = parsed else { return ("Enter a whole number of 1 or more.", true) }
        if value < current {
            return ("The oldest entries beyond \(value), and their recordings, will be removed.", true)
        }
        if value > Self.largeHistory {
            return ("More than \(Self.largeHistory) entries keeps more recordings on disk.", true)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(label: "Entries to keep", scheme: scheme) {
                TextField("", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .accessibilityLabel("History entries to keep")
            }
            if let note {
                Text(note.text)
                    .font(.system(size: 11))
                    .foregroundColor(note.isWarning ? Color(nsColor: .systemOrange) : .textSecondary(for: scheme))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .padding(.top, -4)
            }
        }
        .onAppear { draft = String(current) }
        .onChange(of: current) { _, value in draft = String(value) }
        .onChange(of: resetCount) { draft = String(current) }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    private func commit() {
        guard let value = parsed else {
            draft = String(current)
            return
        }
        if value != current { onCommit(value) }
    }
}

// MARK: - Server address row

/// Applies on Return or when the field loses focus. A rejected address stays in the field, unsaved.
private struct ServerAddressRow: View {
    let current: String
    let resetCount: Int
    let scheme: ColorScheme
    let onCommit: (String) throws -> Void

    @State private var draft = ""
    @State private var error: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Local server address")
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
        .onAppear(perform: showCurrent)
        .onChange(of: current) { showCurrent() }
        .onChange(of: resetCount) { showCurrent() }
        .onChange(of: draft) { error = nil }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    private func showCurrent() {
        draft = current
        error = nil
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

// MARK: - Permission row

private struct PermissionRow: View {
    let permission: PermissionType
    @ObservedObject var permissions: PermissionManager
    let scheme: ColorScheme

    private var status: PermissionManager.PermissionStatus { permissions.status(for: permission) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: status.icon)
                    .font(.system(size: 14))
                    .foregroundColor(Color(nsColor: status.color))
                    .help(status.displayText)
                    .accessibilityLabel("\(permission.displayName): \(status.displayText)")

                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.displayName)
                        .font(.system(size: 13))
                        .foregroundColor(.textPrimary(for: scheme))
                    Text(permission.description)
                        .font(.system(size: 11))
                        .foregroundColor(.textTertiary(for: scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !status.isAuthorized {
                    Text(status.displayText)
                        .font(.system(size: 12))
                        .foregroundColor(.textSecondary(for: scheme))
                        .fixedSize()
                }

                SettingsActionButton(
                    icon: status.isAuthorized ? "gearshape" : "lock.open",
                    label: "\(permissions.primaryActionText(for: permission)) \(permission.displayName) permission",
                    scheme: scheme
                ) {
                    permissions.performPrimaryAction(for: permission)
                }
            }
            if permission == .accessibility && !status.isAuthorized {
                HStack(spacing: 8) {
                    Text("Enable \(permissions.applicationName) in System Settings. Use + to add it if missing.")
                        .font(.system(size: 11))
                        .foregroundColor(.textSecondary(for: scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    SettingsActionButton(icon: "folder", label: "Show \(permissions.applicationName) in Finder", scheme: scheme) {
                        permissions.showApplicationInFinder()
                    }
                }
                .padding(.leading, 26)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }
}

// MARK: - Icon action

private struct SettingsActionButton: View {
    let icon: String
    let label: String
    let scheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(.accentLink(for: scheme))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isHovered ? Color.accentLink(for: scheme).opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Provider picker

private struct ProviderMenu: View {
    @Binding var selection: String
    let scheme: ColorScheme
    let onChange: (String) -> Void

    private let options: [(String, String)] = [
        ("fluidaudio.parakeet.v3", "Parakeet v3 — multilingual"),
        ("fluidaudio.parakeet.v2", "Parakeet v2 — English only"),
    ]

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { tag, label in
                Button(label) { selection = tag; onChange(tag) }
            }
        } label: {
            PickerLabel(text: options.first(where: { $0.0 == selection })?.1 ?? "", scheme: scheme)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

// MARK: - Input device picker

private struct InputDeviceMenu: View {
    /// Core Audio device UID, or `nil` for the system default.
    let selection: String?
    let devices: [AudioInputDevice]
    let systemDefaultName: String?
    let scheme: ColorScheme
    let onChange: (String?) -> Void

    var body: some View {
        Menu {
            Button(systemDefaultLabel) { onChange(nil) }
            if !devices.isEmpty { Divider() }
            ForEach(devices) { device in
                Button(device.name) { onChange(device.uid) }
            }
        } label: {
            PickerLabel(text: currentLabel, scheme: scheme)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var systemDefaultLabel: String {
        guard let systemDefaultName else { return "System default" }
        return "System default — \(systemDefaultName)"
    }

    /// A pinned device that isn't in the list has been unplugged — the recorder
    /// falls back to the system default, so say so rather than showing a blank.
    private var currentLabel: String {
        guard let selection else { return systemDefaultLabel }
        return devices.first(where: { $0.uid == selection })?.name ?? "Not connected — using default"
    }
}

// MARK: - Picker chrome

private struct PickerLabel: View {
    let text: String
    let scheme: ColorScheme
    var minWidth: CGFloat = 220

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.textPrimary(for: scheme))
                .lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10))
                .foregroundColor(
                    scheme == .dark
                    ? Color(hex: 0xF5F1EA, opacity: 0.55)
                    : Color(hex: 0x1F1D1A, opacity: 0.60)
                )
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .frame(minWidth: minWidth)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.pickerBackground(for: scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.pickerBorder(for: scheme), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 2, x: 0, y: 1)
        )
    }
}

// MARK: - Keycaps

private struct KeycapsView: View {
    let hotkey: String
    let scheme: ColorScheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keycaps.enumerated()), id: \.offset) { i, cap in
                if i > 0 {
                    Text("+")
                        .font(.system(size: 11))
                        .foregroundColor(.textTertiary(for: scheme))
                }
                KeycapView(symbol: cap, scheme: scheme)
            }
        }
    }

    private var keycaps: [String] {
        let modifiers: Set<Character> = ["⌘", "⇧", "⌥", "⌃"]
        var result: [String] = []
        var keyStart = hotkey.startIndex
        for idx in hotkey.indices {
            guard modifiers.contains(hotkey[idx]) else { break }
            result.append(String(hotkey[idx]))
            keyStart = hotkey.index(after: idx)
        }
        let key = String(hotkey[keyStart...])
        if !key.isEmpty { result.append(key) }
        return result
    }
}

private struct KeycapView: View {
    let symbol: String
    let scheme: ColorScheme

    var body: some View {
        Text(symbol)
            .font(.system(size: 13))
            .foregroundColor(.textPrimary(for: scheme))
            .frame(minWidth: 32, minHeight: 26)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.keycapFace(for: scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(Color.keycapBorder(for: scheme), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.04), radius: 0, x: 0, y: 1)
            )
    }
}

#Preview {
    SettingsTabView(settings: SettingsManager(), permissions: PermissionManager(), voices: ReadAloudVoices())
        .frame(width: 520, height: 580)
}
