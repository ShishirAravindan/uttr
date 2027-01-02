import Foundation
import AppKit
import QuartzCore

@MainActor
class MenuBarIconManager: ObservableObject {

    // MARK: - Properties
    private let logger = Logger()
    private weak var statusItem: NSStatusItem?
    #if DEBUG
    private let mark = MarkView(badge: "D")
    #else
    private let mark = MarkView()
    #endif

    // MARK: - Initialization
    init(statusItem: NSStatusItem) {
        self.statusItem = statusItem
        logger.log("[MenuBarIconManager] Initialized", level: .debug)
        statusItem.length = mark.width
        if let button = statusItem.button {
            let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "uttr"
            button.toolTip = appName
            button.setAccessibilityLabel(appName)
            mark.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(mark)
            NSLayoutConstraint.activate([
                mark.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                mark.widthAnchor.constraint(equalToConstant: mark.width),
                mark.topAnchor.constraint(equalTo: button.topAnchor),
                mark.bottomAnchor.constraint(equalTo: button.bottomAnchor)
            ])
        }
        // Visible at once, so the slot is never blank while the model loads.
        show(.rest)
    }

    // MARK: - Public Methods

    /// Indicate the transcription model is still downloading or loading.
    func setLoadingState() {
        show(.loading)
    }

    /// The speech model became ready: loading resolves into the face.
    func playLaunchTransition() {
        logger.log("[MenuBarIconManager] Playing launch transition", level: .debug)
        iconGeneration += 1
        mark.resolveLoadingToRest()
        describe(.rest)
    }

    /// Transition to ready state (the mark at rest)
    func setReadyState() {
        show(.rest)
    }

    /// Show that the microphone is open
    func setRecordingState() {
        show(.listening)
    }

    /// Show processing state after recording stops
    func setProcessingState() {
        show(.transcribing)
    }

    /// Show that text is being rewritten
    func setTransformingState() {
        show(.rewriting)
    }

    /// Show that selected text is being read aloud
    func setSpeakingState() {
        show(.speaking)
    }

    /// Show success state briefly
    func showSuccessState(then restore: (() -> Void)? = nil) {
        show(.delivered)
        scheduleRestore(after: 0.8, restore)
    }

    /// Show that the text was left on the clipboard instead of pasted
    func showClipboardState(then restore: (() -> Void)? = nil) {
        show(.clipboard)
        scheduleRestore(after: 1.2, restore)
    }

    /// Show error state briefly
    func showErrorState(then restore: (() -> Void)? = nil) {
        show(.failed)
        scheduleRestore(after: 0.8, restore)
    }

    /// One soft dip in the icon's opacity, a single breath of the recording pulse,
    /// for a hotkey that was ignored. The state and icon stay as they are.
    func nudge() {
        guard let button = statusItem?.button else { return }
        button.wantsLayer = true
        let dip = CAKeyframeAnimation(keyPath: "opacity")
        dip.values = [1.0, 0.4, 1.0]
        dip.keyTimes = [0, 0.5, 1]
        dip.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        dip.duration = 0.4
        button.layer?.add(dip, forKey: nudgeKey)
    }

    // MARK: - Private Methods

    private let nudgeKey = "nudge"

    /// Bumped by every icon change, so a flash's delayed restore never overrides a newer state.
    private var iconGeneration = 0

    private func show(_ state: MarkState) {
        logger.log("[MenuBarIconManager] Showing \(state.rawValue)", level: .debug)
        iconGeneration += 1
        mark.show(state)
        describe(state)
    }

    private func describe(_ state: MarkState) {
        statusItem?.button?.setAccessibilityValue(state.accessibilityValue)
    }

    private func scheduleRestore(after delay: TimeInterval, _ restore: (() -> Void)?) {
        let generation = iconGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == self.iconGeneration else { return }
            (restore ?? self.setReadyState)()
        }
    }
}
