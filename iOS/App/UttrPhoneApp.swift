import SwiftUI

@main
struct UttrPhoneApp: App {
    init() {
        // Runs before an intent, even when iOS launches the app in the background for one.
        DictateIntent.toggle = { try await BackgroundDictation.shared.toggle() }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let preview = DebugLaunch.requested { preview } else { HomeView() }
            #else
            HomeView()
            #endif
        }
    }
}
