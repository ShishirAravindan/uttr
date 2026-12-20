#if !DEBUG
import Cocoa
import Combine
import Sparkle

@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate, @MainActor SPUStandardUserDriverDelegate {
    static let shared = AppUpdates()
    @Published private(set) var available = false
    @Published private(set) var automatic = false
    @Published private(set) var checking = false
    @Published private var idle = true
    var canCheck: Bool { available && idle && !checking }

    private let choiceKey = "uttr.updateChecksChosen"
    private var controller: SPUStandardUpdaterController?
    private var idleTask: Task<Void, Never>?
    private var deferredPrompt = false
    private var retryManualCheck = false
    private var pendingConsent = false
    private var pendingInstall: (() -> Void)?

    func start(allowPrompt: Bool) {
        let info = Bundle.main.infoDictionary
        guard let key = info?["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let feed = info?["SUFeedURL"] as? String, URL(string: feed)?.scheme == "https"
        else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        let defaults = UserDefaults.standard
        let chosen = defaults.bool(forKey: choiceKey)
        if !chosen { controller.updater.automaticallyChecksForUpdates = false }
        do {
            try controller.updater.start()
        } catch {
            NSLog("Unable to start update checks: %@", error.localizedDescription)
            return
        }
        available = true
        automatic = controller.updater.automaticallyChecksForUpdates

        // Keep first launch and permission onboarding free of additional prompts.
        let launchedKey = "uttr.hasLaunchedWithUpdates"
        pendingConsent = !chosen && allowPrompt && defaults.bool(forKey: launchedKey)
        defaults.set(true, forKey: launchedKey)
        if pendingConsent { DispatchQueue.main.async { self.resumeWhenIdle() } }
    }

    func setAutomatic(_ enabled: Bool) {
        pendingConsent = false
        UserDefaults.standard.set(true, forKey: choiceKey)
        automatic = enabled
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func check() {
        guard canCheck else { return }
        checking = true
        controller?.checkForUpdates(nil)
    }

    func setIdle(_ value: Bool) {
        idleTask?.cancel()
        idle = false
        guard value else { return }
        // Paste completion precedes clipboard restoration by half a second.
        idleTask = Task {
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            idle = true
            resumeWhenIdle()
        }
    }

    private func resumeWhenIdle() {
        guard idle else { return }
        if let install = pendingInstall {
            pendingInstall = nil
            install()
        } else if deferredPrompt {
            deferredPrompt = false
            controller?.checkForUpdates(nil)
        } else if retryManualCheck && !checking {
            retryManualCheck = false
            check()
        } else if pendingConsent && !checking {
            pendingConsent = false
            let alert = NSAlert()
            alert.messageText = "Automatically check for updates?"
            alert.informativeText = "uttr can periodically contact GitHub to check for new versions. You choose when to download and install. You can change this in Settings."
            alert.addButton(withTitle: "Check Automatically")
            alert.addButton(withTitle: "Check Manually")
            setAutomatic(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    // Sparkle can finish a scheduled request after a recording has started.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { idle }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        deferredPrompt = !handleShowingUpdate
        checking = false
        // Sparkle delivers a deferred reminder on the next run loop. The
        // coordinator may already have returned to idle by the time it arrives.
        if deferredPrompt { resumeWhenIdle() }
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        try requireIdle(for: updateCheck)
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        // User-initiated checks bypass Sparkle's scheduled reminder delegate.
        if updateCheck == .updates { try requireIdle(for: updateCheck) }
    }

    private func requireIdle(for check: SPUUpdateCheck) throws {
        guard idle else {
            retryManualCheck = check == .updates
            // Sparkle treats cancellation as silent. An ordinary error would
            // open another alert in the middle of the user's dictation.
            throw NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationCanceledError.rawValue))
        }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                 error: Error?) {
        checking = false
        deferredPrompt = false
        if retryManualCheck { DispatchQueue.main.async { self.resumeWhenIdle() } }
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard !idle else { return false }
        pendingInstall = installHandler
        return true
    }
}
#endif
