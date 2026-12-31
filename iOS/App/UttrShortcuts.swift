import AppIntents

/// Puts Dictate in the Shortcuts app and Siri without any setup.
struct UttrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DictateIntent(), phrases: ["Dictate with \(.applicationName)"],
                    shortTitle: "Dictate", systemImageName: "waveform")
    }
}
