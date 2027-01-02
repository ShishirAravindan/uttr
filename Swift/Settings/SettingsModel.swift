import SwiftUI

enum SettingsPage: CaseIterable {
    case general, history, dictate, instruct, readAloud, advanced

    var title: String {
        switch self {
        case .general: return "General"
        case .history: return "History"
        case .dictate: return "Dictate"
        case .instruct: return "Instruct"
        case .readAloud: return "Read Aloud"
        case .advanced: return "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .history: return "clock"
        case .dictate: return "mic"
        case .instruct: return "text.badge.plus"
        case .readAloud: return "speaker.wave.2"
        case .advanced: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// State that has to outlive the pages, since switching pages discards their views.
final class SettingsModel: ObservableObject {
    @Published var page: SettingsPage {
        didSet { if page != oldValue { endShortcutCapture() } }
    }
    @Published var columnVisibility = NavigationSplitViewVisibility.all
    @Published var promptDraft: String
    @Published var serverDraft: String
    @Published var serverError: String?
    @Published var capturingAction: HotkeyAction?
    @Published var shortcutConflict: String?
    let hotkeyRecorder = HotkeyRecorder()

    init(settings: SettingsManager, page: SettingsPage = .general) {
        self.page = page
        promptDraft = settings.cleanupPrompt
        serverDraft = settings.cleanupBaseURL ?? ""
    }

    func discardDrafts(_ settings: SettingsManager) {
        promptDraft = settings.cleanupPrompt
        serverDraft = settings.cleanupBaseURL ?? ""
        serverError = nil
    }

    /// Global shortcuts stay paused while one is being captured.
    func endShortcutCapture() {
        hotkeyRecorder.stopRecording()
        shortcutConflict = nil
    }

    func toggleSidebar() {
        columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
    }
}
