import SwiftUI

struct CleanupSection: View {
    @ObservedObject var settings: SettingsManager
    @State private var promptDraft = ""
    @State private var cleanupModels: [String] = []
    @State private var cleanupDiscoveryMessage: String?
    @State private var cleanupLoading = false
    @State private var cleanupRefreshID = 0
    @State private var cleanupDiscoveryTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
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
        .onAppear {
            promptDraft = settings.cleanupPrompt
            refreshCleanupModels()
        }
        .onDisappear {
            cleanupRefreshID += 1
            cleanupDiscoveryTask?.cancel()
            cleanupDiscoveryTask = nil
        }
        .onChange(of: settings.cleanupBaseURL) {
            cleanupModels = []
            refreshCleanupModels()
        }
        .onChange(of: settings.resetCount) {
            promptDraft = settings.cleanupPrompt
            refreshCleanupModels()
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
}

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
