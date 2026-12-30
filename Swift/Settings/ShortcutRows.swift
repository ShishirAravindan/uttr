import SwiftUI

struct ShortcutsSection: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var hotkeyRecorder: HotkeyRecorder
    @State private var capturingAction: HotkeyAction?
    @State private var shortcutConflict: (action: HotkeyAction, message: String)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Shortcuts") {
            SettingsCard(scheme: scheme) {
                ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { index, action in
                    if index > 0 { RowDivider(scheme: scheme) }
                    shortcutRow(for: action)
                }
            }
        }
        .onDisappear { hotkeyRecorder.stopRecording() }
        .onChange(of: settings.resetCount) { shortcutConflict = nil }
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
