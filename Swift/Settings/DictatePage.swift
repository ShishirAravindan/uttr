import SwiftUI

struct DictatePage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: SettingsManager
    @StateObject private var audioDevices = AudioDeviceManager()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsPageScaffold {
            SectionBlock {
                SettingsCard(scheme: scheme) {
                    ShortcutRow(action: .record, model: model, settings: settings)
                    RowDivider(scheme: scheme)
                    SettingRow(label: "Microphone", scheme: scheme) {
                        InputDeviceMenu(
                            selection: settings.inputDeviceUID,
                            devices: audioDevices.inputDevices,
                            systemDefaultName: audioDevices.systemDefaultInputName,
                            scheme: scheme
                        ) {
                            settings.updateInputDevice($0)
                        }
                    }
                    RowDivider(scheme: scheme)
                    SettingRow(label: "Model", scheme: scheme) {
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
                    RowDivider(scheme: scheme)
                    tidyToggle
                }
            }
        }
    }

    private var tidyToggle: some View {
        Toggle(isOn: Binding(
            get: { settings.cleanDictation },
            set: { settings.updateCleanDictation($0) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tidy dictation")
                    .font(.system(size: 13))
                    .foregroundColor(.textPrimary(for: scheme))
                Text("Tidies \(settings.getHotkeyDisplayString()) text with your Instruct model before it pastes")
                    .font(.system(size: 11))
                    .foregroundColor(.textSecondary(for: scheme))
                Text("Apple cleanup falls back to the original transcript. Local cleanup errors leave the transcript in history without pasting.")
                    .font(.system(size: 11))
                    .foregroundColor(.textTertiary(for: scheme))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }
}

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
