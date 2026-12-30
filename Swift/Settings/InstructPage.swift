import SwiftUI

struct InstructPage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: SettingsManager
    @State private var cleanupModels: [String] = []
    @State private var cleanupDiscoveryMessage: String?
    @State private var cleanupLoading = false
    @State private var cleanupDiscoveryFailed = false
    @State private var cleanupRefreshID = 0
    @State private var cleanupDiscoveryTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsPageScaffold {
            SectionBlock {
                SettingsCard(scheme: scheme) {
                    ShortcutRow(action: .cleanSelection, model: model, settings: settings)
                    RowDivider(scheme: scheme)
                    modelRow
                }
            }
            SectionBlock(label: "Default instruction") {
                SettingsCard(scheme: scheme) { instructionEditor }
            }
        }
        .onAppear { refreshCleanupModels() }
        .onDisappear {
            cleanupRefreshID += 1
            cleanupDiscoveryTask?.cancel()
            cleanupDiscoveryTask = nil
        }
        // The address is committed as the Advanced page goes away, which can be after this one appears.
        .onChange(of: settings.cleanupBaseURL) {
            cleanupModels = []
            refreshCleanupModels()
        }
        .onChange(of: settings.resetCount) { refreshCleanupModels() }
    }

    private var modelRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Model")
                    .font(.system(size: 13))
                    .foregroundColor(.textPrimary(for: scheme))
                Spacer()
                StatusDot(state: modelStatus.0, description: modelStatus.1)
                Picker("Model", selection: Binding(get: { settings.cleanupModel ?? "" }, set: { settings.updateCleanupModel($0.isEmpty ? nil : $0) })) {
                    Text("Apple Intelligence").tag("")
                    if let selected = settings.cleanupModel, !cleanupModels.contains(selected) {
                        Text("\(selected) (unavailable)").tag(selected)
                    }
                    ForEach(cleanupModels, id: \.self) { model in Text(model).tag(model) }
                }
                .labelsHidden()
                .fixedSize()
                if settings.cleanupBaseURL != nil || settings.cleanupModel != nil {
                    SettingsActionButton(icon: "arrow.clockwise", label: "Refresh models", scheme: scheme) {
                        refreshCleanupModels()
                    }
                    .disabled(cleanupLoading)
                }
            }
            Group {
                if cleanupLoading {
                    Text("Loading models…")
                } else if let message = cleanupDiscoveryMessage {
                    Text(message)
                }
                if settings.cleanupModel == nil && !CleanupBackendFactory.isModelAvailable {
                    Text("Instruct needs Apple Intelligence on macOS 26 or later.")
                }
            }
            .font(.system(size: 11))
            .foregroundColor(.textSecondary(for: scheme))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }

    private var modelStatus: (StatusDot.State, String) {
        guard let selected = settings.cleanupModel else {
            return CleanupBackendFactory.isModelAvailable
                ? (.ok, "Ready · built into macOS") : (.bad, "Apple Intelligence unavailable")
        }
        if cleanupLoading { return (.busy, "Loading models") }
        guard cleanupModels.contains(selected) else {
            return (.bad, cleanupDiscoveryFailed ? "Server unreachable" : "Model unavailable")
        }
        let server = settings.cleanupBaseURL.flatMap { URLComponents(string: $0) }
        let address = [server?.host, server?.port.map(String.init)].compactMap { $0 }.joined(separator: ":")
        return (.ok, "Ready · \(address)")
    }

    private var instructionEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Instruction")
                .font(.system(size: 13))
                .foregroundColor(.textPrimary(for: scheme))
            Text("Used by \(settings.displayString(for: settings.cleanupHotkey)) and by Tidy dictation.")
                .font(.system(size: 11))
                .foregroundColor(.textTertiary(for: scheme))
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $model.promptDraft)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 180)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.pickerBackground(for: scheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(Color.pickerBorder(for: scheme), lineWidth: 0.5)
                        )
                )
                .accessibilityLabel("Default instruction")
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Restore default") {
                    settings.updateCleanupPrompt(CleanupPrompt.standard)
                    model.promptDraft = settings.cleanupPrompt
                }
                .disabled(settings.customCleanupPrompt == nil && model.promptDraft == CleanupPrompt.standard)
                Button("Save") {
                    settings.updateCleanupPrompt(model.promptDraft)
                    model.promptDraft = settings.cleanupPrompt
                }
                .disabled(model.promptDraft == settings.cleanupPrompt)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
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
        cleanupDiscoveryFailed = false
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
                cleanupDiscoveryFailed = true
                cleanupDiscoveryMessage = (error as? LocalCleanupError)?.message ?? "Could not load models from the server."
            }
            cleanupLoading = false
        }
    }
}
