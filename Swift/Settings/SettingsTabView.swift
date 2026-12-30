import SwiftUI

struct SettingsTabView: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var voices: ReadAloudVoices
    @StateObject private var hotkeyRecorder = HotkeyRecorder()
    @Environment(\.colorScheme) var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Color.windowBackground(for: scheme).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    PermissionsSection(permissions: permissions)
                    AudioSection(settings: settings)
                    TranscriptionSection(settings: settings)
                    VoiceSection(settings: settings, voices: voices)
                    VoiceStorageSection(settings: settings, voices: voices)
                    ShortcutsSection(settings: settings, hotkeyRecorder: hotkeyRecorder)
                    PlaybackSpeedSection(settings: settings)
                    HistorySection(settings: settings)
                    CleanupSection(settings: settings)
                    DeveloperSection(settings: settings)
                    ResetSection(settings: settings, hotkeyRecorder: hotkeyRecorder)
                    AboutSection()
                }
                .padding(.top, 24)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
        }
    }
}

#Preview {
    SettingsTabView(settings: SettingsManager(), permissions: PermissionManager(), voices: ReadAloudVoices())
        .frame(width: 520, height: 580)
}
