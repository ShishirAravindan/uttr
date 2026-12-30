import SwiftUI

struct HistoryPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject private var history = HistoryManager.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsPageScaffold {
            HistorySection(settings: settings)
            if history.transcriptions.isEmpty {
                emptyState
            } else {
                entries
            }
        }
    }

    private var entries: some View {
        LazyVStack(spacing: 12) {
            HStack {
                Text("Your latest results, ready to copy.")
                Spacer()
                Text("\(history.transcriptions.count) recent")
            }
            .font(.system(size: 11))
            .foregroundColor(.textSecondary(for: scheme))
            ForEach(history.transcriptions) { transcription in
                TranscriptionCard(transcription: transcription)
            }
        }
    }

    private var emptyState: some View {
        SettingsCard(scheme: scheme) {
            VStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 24))
                    .foregroundColor(.textTertiary(for: scheme))
                    .accessibilityHidden(true)

                Text("No transcriptions yet")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.textPrimary(for: scheme))

                Text("Record with your shortcut to see recent transcriptions here.")
                    .font(.system(size: 12))
                    .foregroundColor(.textSecondary(for: scheme))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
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
                    // Restore before focus leaves, or a half-typed limit deletes entries.
                    .onExitCommand {
                        draft = String(current)
                        isFocused = false
                    }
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

private struct TranscriptionCard: View {
    let transcription: TranscriptionEntry
    @State private var isCopied = false
    @State private var isHovered = false
    @State private var showsOriginal = false
    @Environment(\.colorScheme) var scheme
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Main Content
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(transcription.kind.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.textSecondary(for: scheme))
                    Text("·")
                    Text(transcription.timestamp, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                }
                .font(.system(size: 11))
                .foregroundColor(.textTertiary(for: scheme))
                
                // Transcription Text
                Text(transcription.text)
                    .font(.system(size: 13))
                    .foregroundColor(.textPrimary(for: scheme))
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if let original = transcription.originalText {
                    DisclosureGroup(isExpanded: $showsOriginal) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(original)
                                .font(.system(size: 12))
                                .foregroundColor(.textSecondary(for: scheme))
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            Button("Copy original") { copy(original) }
                                .buttonStyle(.link)
                                .font(.system(size: 11))
                        }
                        .padding(.top, 4)
                    } label: {
                        Text(transcription.kind == .dictation ? "Original transcription" : "Original text")
                            .font(.system(size: 11))
                            .foregroundColor(.textTertiary(for: scheme))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            // Clipboard Icon Button
            Button(action: copyToClipboard) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 13))
                    .foregroundColor(isCopied ? Color(nsColor: .systemGreen) : .accentLink(for: scheme))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isHovered ? Color.accentLink(for: scheme).opacity(0.08) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCopied ? "Copied" : "Copy transcription")
            .accessibilityLabel(isCopied ? "Transcription copied" : "Copy transcription")
            .onHover { isHovered = $0 }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.cardBackground(for: scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.cardBorder(for: scheme), lineWidth: 0.5)
                )
        )
    }
    
    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func copyToClipboard() {
        copy(transcription.text)
        
        withAnimation(.easeInOut(duration: 0.2)) {
            isCopied = true
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation(.easeInOut(duration: 0.2)) {
                isCopied = false
            }
        }
    }
    
}
