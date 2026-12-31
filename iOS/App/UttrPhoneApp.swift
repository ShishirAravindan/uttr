import SwiftUI

@main
struct UttrPhoneApp: App {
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
