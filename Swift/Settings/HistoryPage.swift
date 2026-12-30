import SwiftUI

struct HistoryPage: View {
    @ObservedObject var settings: SettingsManager

    var body: some View {
        SettingsPageScaffold {
            HistorySection(settings: settings)
        }
    }
}

private struct HistorySection: View {
    @ObservedObject var settings: SettingsManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Keep") {
            SettingsCard(scheme: scheme) {
                HistoryLimitRow(current: settings.historyMaxEntries, resetCount: settings.resetCount, scheme: scheme) {
                    settings.updateHistoryMaxEntries($0)
                }
            }
        }
    }
}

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
