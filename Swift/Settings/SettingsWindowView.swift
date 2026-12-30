import SwiftUI

struct SettingsWindowView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: SettingsManager
    let permissions: PermissionManager
    let voices: ReadAloudVoices
    let onRetrySpeechModel: () -> Void

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            List(selection: Binding<SettingsPage?>(get: { model.page }, set: { model.page = $0 ?? model.page })) {
                links(.general, .history)
                Divider()
                links(.dictate, .instruct, .readAloud)
                Divider()
                links(.advanced)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            page.navigationTitle(model.page.title)
        }
        .frame(minWidth: 660, minHeight: 390)
        .onChange(of: settings.resetCount) { model.discardDrafts(settings) }
    }

    private func links(_ pages: SettingsPage...) -> some View {
        ForEach(pages, id: \.self) { page in
            Label(page.title, systemImage: page.symbol).tag(page)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch model.page {
        case .general: GeneralPage(permissions: permissions)
        case .history: HistoryPage(settings: settings)
        case .dictate: DictatePage(model: model, settings: settings, onRetry: onRetrySpeechModel)
        case .instruct: InstructPage(model: model, settings: settings)
        case .readAloud: ReadAloudPage(model: model, settings: settings, voices: voices)
        case .advanced: AdvancedPage(model: model, settings: settings, voices: voices)
        }
    }
}
