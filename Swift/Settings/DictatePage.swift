import SwiftUI

struct AudioSection: View {
    @ObservedObject var settings: SettingsManager
    @StateObject private var audioDevices = AudioDeviceManager()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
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
}

struct TranscriptionSection: View {
    @ObservedObject var settings: SettingsManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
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
