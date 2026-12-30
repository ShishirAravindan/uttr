import SwiftUI

/// The "Shortcut" row at the top of each action's page.
struct ShortcutRow: View {
    let action: HotkeyAction
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var recorder: HotkeyRecorder
    @Environment(\.colorScheme) private var scheme

    init(action: HotkeyAction, model: SettingsModel, settings: SettingsManager) {
        self.action = action
        self.model = model
        self.settings = settings
        recorder = model.hotkeyRecorder
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
            if let conflict = model.shortcutConflict {
                Text(conflict)
                    .font(.system(size: 11))
                    .foregroundColor(Color(nsColor: .systemOrange))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .padding(.top, -4)
            }
        }
        .onChange(of: recorder.isRecordingComplete) { _, complete in
            if complete { save() }
        }
    }

    private var controls: some View {
        SettingRow(label: "Shortcut", scheme: scheme) {
            if recorder.isRecording && model.capturingAction == action {
                Text("Press your shortcut…")
                    .font(.system(size: 13))
                    .foregroundColor(.textTertiary(for: scheme))
            } else {
                HStack(spacing: 6) {
                    KeycapsView(hotkey: settings.displayString(for: settings.hotkey(for: action)), scheme: scheme)
                    SettingsActionButton(icon: "pencil", label: "Change \(action.title) shortcut", scheme: scheme) {
                        model.capturingAction = action
                        model.shortcutConflict = nil
                        recorder.startRecording()
                    }
                }
            }
        }
    }

    private func save() {
        guard model.capturingAction == action else { return }
        let (keyCode, modifiers) = recorder.getHotkeyConfiguration()
        let hotkey = HotkeyConfig(keyCode: keyCode, modifiers: modifiers)
        if let other = settings.action(using: hotkey, otherThan: action) {
            model.shortcutConflict = "\(settings.displayString(for: hotkey)) is already the \(other.title) shortcut."
        } else {
            settings.updateHotkey(hotkey, for: action)
            NotificationCenter.default.post(name: .hotkeySettingsChanged, object: nil)
        }
        recorder.stopRecording()
    }
}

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
