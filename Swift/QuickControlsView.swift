import SwiftUI

/// Owned by AppDelegate, which feeds it playback and carries out what the panel asks for.
final class QuickControlsModel: ObservableObject {
    @Published var readAloudPlayback: ReadAloudPlayback?
    /// Set on every opening; relative times are measured from it.
    @Published var openedAt = Date()
    var onCopy: (String) -> Void = { _ in }
    var onStopReadAloud: () -> Void = {}
    var onSkipReadAloud: () -> Void = {}
    var onOpenSettings: () -> Void = {}
}

/// The menu-bar panel: five tiles that never move, appear or disappear.
struct QuickControlsView: View {
    @ObservedObject var model: QuickControlsModel
    @ObservedObject var settings: SettingsManager
    @ObservedObject var history: HistoryManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let last = QuickControls.lastResult(in: history.transcriptions)
        VStack(spacing: 8) {
            quitButton
            CopyTile(label: last.map { "Last result · " + QuickControls.age(of: $0.timestamp, now: model.openedAt) } ?? "Last result",
                     name: "Copy last result", text: last?.text, placeholder: "Nothing yet", onCopy: model.onCopy)
            CopyTile(label: "Original text", name: "Copy original text", text: last?.originalText,
                     placeholder: "Nothing was tidied", onCopy: model.onCopy)
            HStack(spacing: 8) {
                Toggle("Tidy dictation", isOn: Binding(
                    get: { settings.cleanDictation },
                    set: { settings.updateCleanDictation($0) }
                ))
                .toggleStyle(TileToggleStyle())
                PlaybackSpeedControl(settings: settings)
                    .padding(.horizontal, 10)
                    .tile()
            }
            NowReadingTile(playback: model.readAloudPlayback,
                           onSkip: model.onSkipReadAloud, onStop: model.onStopReadAloud)
            Divider()
            settingsButton
        }
        .padding(12)
        .frame(width: 300)
        .foregroundStyle(Color.textPrimary(for: scheme))
    }

    private var quitButton: some View {
        HStack {
            Spacer()
            Button { NSApplication.shared.terminate(nil) } label: {
                Image(systemName: "power")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .frame(width: 24, height: 20)
                    .contentShape([.interaction, .focusEffect], Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
            .help("Quit uttr  ⌘Q")
            .accessibilityLabel("Quit uttr (⌘Q)")
        }
    }

    private var settingsButton: some View {
        Button(action: model.onOpenSettings) {
            HStack(spacing: 4) {
                Text("Settings")
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.textSecondary(for: scheme))
            .frame(maxWidth: .infinity, minHeight: 20)
            .contentShape([.interaction, .focusEffect], Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(",")
        .help("Settings  ⌘,")
        .accessibilityLabel("Open the settings window (⌘,)")
    }
}

// MARK: - Tiles

private struct TileBackground: ViewModifier {
    var isOn = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        content
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(shape.fill(isOn ? Color.accentColor : Color.textPrimary(for: scheme).opacity(0.06)))
            .contentShape([.interaction, .focusEffect], shape)
    }
}

private extension View {
    func tile(isOn: Bool = false) -> some View {
        modifier(TileBackground(isOn: isOn))
    }
}

/// Copies `text` on click and briefly shows only a copied mark.
private struct CopyTile: View {
    let label: String
    let name: String
    let text: String?
    let placeholder: String
    let onCopy: (String) -> Void

    @State private var isCopied = false
    @State private var reset: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: copy) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textSecondary(for: scheme))
                Text(text ?? placeholder)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .opacity(isCopied ? 0 : 1)
            .tile(isOn: isCopied)
            .overlay {
                if isCopied {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(text == nil)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isCopied)
        .accessibilityLabel(name)
        .accessibilityValue(text.map { "\(label). \($0)" } ?? placeholder)
    }

    private func copy() {
        guard let text else { return }
        onCopy(text)
        isCopied = true
        AccessibilityNotification.Announcement("Copied").post()
        reset?.cancel()
        reset = Task {
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { isCopied = false }
        }
    }
}

private struct TileToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        TileToggle(configuration: configuration)
    }
}

private struct TileToggle: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: configuration.isOn ? "checkmark" : "text.badge.star")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(configuration.isOn ? Color.white.opacity(0.22)
                                              : Color.textPrimary(for: scheme).opacity(0.08)))
                    .accessibilityHidden(true)
                configuration.label
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .foregroundStyle(configuration.isOn ? Color.white : Color.textPrimary(for: scheme))
            .padding(.horizontal, 8)
            .tile(isOn: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

private struct NowReadingTile: View {
    let playback: ReadAloudPlayback?
    let onSkip: () -> Void
    let onStop: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var isPreparing: Bool {
        switch playback {
        case .readingSelection, .loadingVoice, .buffering: return true
        case .playing, nil: return false
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            icon
                .frame(width: 26, height: 26)
                .background(Circle().fill(playback == nil ? Color.textPrimary(for: scheme).opacity(0.08) : Color.accentColor))
                .opacity(playback == nil ? 0.45 : 1)
                .accessibilityHidden(true)
            status
                .opacity(playback == nil ? 0.45 : 1)
            Spacer(minLength: 0)
            CircleButton(symbol: "forward.end.fill", label: "Skip section", action: onSkip)
                .disabled(playback?.canSkip != true)
            CircleButton(symbol: "stop.fill", label: "Stop reading", action: onStop)
                .disabled(playback == nil)
        }
        .padding(.horizontal, 10)
        .tile()
    }

    @ViewBuilder private var icon: some View {
        if isPreparing {
            ProgressView()
                .controlSize(.small)
                .environment(\.colorScheme, .dark)
        } else {
            Image(systemName: "speaker.wave.2")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(playback == nil ? Color.textPrimary(for: scheme) : .white)
        }
    }

    @ViewBuilder private var status: some View {
        if let playback {
            Text(playback.title)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityLabel("Now reading, \(playback.title)")
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text("Now reading")
                    .font(.system(size: 12, weight: .semibold))
                Text("Nothing playing")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textSecondary(for: scheme))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Settings and Quick Controls share the same bounds, step and displayed precision.
struct PlaybackSpeedControl: View {
    @ObservedObject var settings: SettingsManager

    var body: some View {
        let rate = settings.readAloudSettings.playbackRate
        let value = rate.formatted(.number.precision(.fractionLength(1...2))) + "×"
        return HStack(spacing: 0) {
            speedButton("minus", "Slower", faster: false)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
            speedButton("plus", "Faster", faster: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Playback speed")
        .accessibilityValue(value)
    }

    private func speedButton(_ symbol: String, _ label: String, faster: Bool) -> some View {
        let next = QuickControls.playbackRate(after: settings.readAloudSettings.playbackRate, faster: faster,
                                              in: ReadAloudSettings.playbackRateRange)
        return CircleButton(symbol: symbol, label: label) {
            if let next { settings.updateReadAloudPlaybackRate(next) }
        }
        .disabled(next == nil)
    }
}

private struct CircleButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.textPrimary(for: scheme).opacity(0.08)))
                .contentShape([.interaction, .focusEffect], Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
