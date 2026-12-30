import SwiftUI
import Cocoa
import AVFoundation

@main
struct uttr: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    #if !DEBUG
    @StateObject private var updates = AppUpdates.shared
    #endif

    var body: some Scene {
        // The app needs a scene, but the Settings window is AppDelegate's so there is only ever one.
        Settings { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { appDelegate.showSettings() }
                    .keyboardShortcut(",")
                #if !DEBUG
                if updates.available {
                    Button("Check for Updates…") { updates.check() }
                        .disabled(!updates.canCheck)
                }
                #endif
            }
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {

    // MARK: - Properties
    private var statusItem: NSStatusItem?
    private var audioRecorder: AudioRecorder?
    private var hotkeyManager: HotkeyManager?
    private var pasteManager: PasteManager?
    private var transcriptionProvider: TranscriptionProvider?
    private var logger: Logger?
    let settingsManager = SettingsManager()
    let permissionManager = PermissionManager()
    private var notificationManager: NotificationManager?
    private let quickControls = QuickControlsModel()
    private var quickControlsPopover: NSPopover?
    private var menuBarIconManager: MenuBarIconManager?
    private var eventMonitor: Any?

    // Settings window
    private var settingsWindow: NSWindow?
    private var settingsWindowController: NSWindowController?
    private var settingsModel: SettingsModel?

    @MainActor lazy var readAloudVoices = ReadAloudVoices()
    private var readAloud: ReadAloud?
    private var textCleanup: TextCleanup?
    private var coordinator: ActionCoordinator?

    /// Goes up whenever a load starts or is abandoned, so a stale one can't report.
    private var speechModelLoad = 0

    private var speechModel: SpeechModelState {
        switch settingsManager.speechModelStatus {
        case .loading, .downloading: return .loading
        case .ready: return .ready
        case .failed: return .failed
        }
    }

    // MARK: - App Lifecycle
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupComponents()
        setupMenuBar()
        setupCoordinator()
        startTranscriptionProvider()
        requestPermissions()
        #if !DEBUG
        AppUpdates.shared.start(allowPrompt: permissionManager.hasAllPermissions)
        #endif
        logger?.log("=== App Setup Complete ===", level: .info)
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanup()
    }

    // MARK: - Permissions

    /// Runs the first-run permission flow and re-registers the global hotkey the
    /// instant Accessibility is granted, so the user never has to quit and relaunch.
    private func requestPermissions() {
        NotificationCenter.default.addObserver(
            forName: .accessibilityPermissionGranted,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.logger?.log("Accessibility granted — re-registering global hotkey", level: .info)
            self?.hotkeyManager?.refreshHotkeyConfiguration()
        }

        if !permissionManager.hasAllPermissions {
            permissionManager.requestPermissionsForOnboarding()
        }
    }

    // MARK: - Setup
    private func setupComponents() {
        logger = Logger()
        logger?.log("=== Initializing App Setup ===", level: .debug)

        notificationManager = NotificationManager()
        audioRecorder = AudioRecorder()
        audioRecorder?.preferredInputDeviceUID = settingsManager.inputDeviceUID
        audioRecorder?.onInterrupted = { [weak self] in
            MainActor.assumeIsolated { self?.coordinator?.captureInterrupted() }
        }

        hotkeyManager = HotkeyManager(settingsManager: settingsManager)
        pasteManager = PasteManager()
        transcriptionProvider = TranscriptionProviderFactory.make(
            id: settingsManager.transcriptionProviderID
        )
        logger?.log("TranscriptionProvider initialized: \(settingsManager.transcriptionProviderID)", level: .debug)

        hotkeyManager?.onHotkeyEvent = { [weak self] action, phase in
            guard phase == .pressed else { return }
            let request: ActionRequest
            switch action {
            case .record: request = .toggleRecord
            case .readAloud: request = .readAloud
            case .cleanSelection: request = .instruct
            }
            MainActor.assumeIsolated { self?.coordinator?.request(request) }
        }

        quickControls.onOpenSettings = { [weak self] in self?.openSettingsWindow() }
        quickControls.onCopy = { [weak self] text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self?.logger?.log("Copied from Quick Controls (\(text.count) characters)", level: .info)
        }
        quickControls.onStopReadAloud = { [weak self] in
            MainActor.assumeIsolated { self?.coordinator?.stopReadAloud() }
        }
        quickControls.onSkipReadAloud = { [weak self] in
            MainActor.assumeIsolated { self?.coordinator?.skipReadAloud() }
        }

        NotificationCenter.default.addObserver(
            forName: .transcriptionProviderChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in self?.handleSettingsChanged() }

        // The recorder builds a fresh engine per recording, so the new device
        // takes effect on the next one — no need to rebuild anything here.
        NotificationCenter.default.addObserver(
            forName: .inputDeviceChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.audioRecorder?.preferredInputDeviceUID = self.settingsManager.inputDeviceUID
        }

        HistoryManager.shared.setMaxEntries(settingsManager.historyMaxEntries)
        NotificationCenter.default.addObserver(
            forName: .historyMaxEntriesChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            HistoryManager.shared.setMaxEntries(self.settingsManager.historyMaxEntries)
        }

        NotificationCenter.default.addObserver(
            forName: .hotkeyChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.hotkeyManager?.refreshHotkeyConfiguration()
        }

        NotificationCenter.default.addObserver(
            forName: .readAloudPlaybackRateChanged,
            object: settingsManager,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.readAloud?.playbackRate = self.settingsManager.readAloudSettings.playbackRate
            }
        }

        // Show dock icon whenever a titled window is active
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            if let window = notification.object as? NSWindow,
               window.styleMask.contains(.titled) {
                NSApp.setActivationPolicy(.regular)
            }
        }

        // Reset activation policy to accessory when all titled windows have closed
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self?.dismissIfNoWindows()
            }
        }

        logger?.log("App Components Initialized", level: .debug)
    }

    private func startTranscriptionProvider() {
        speechModelLoad += 1
        let load = speechModelLoad
        settingsManager.speechModelStatus = .loading(retryHint: false)
        MainActor.assumeIsolated {
            if (coordinator?.phase ?? .ready) == .ready { menuBarIconManager?.setLoadingState() }
        }
        Task { [weak self] in
            guard let self, let provider = self.transcriptionProvider else { return }
            let needsDownload = !provider.isDownloaded
            do {
                try await provider.prepare { progress in
                    guard load == self.speechModelLoad else { return }
                    let status = self.settingsManager.speechModelStatus
                    let updated = status.updated(with: progress)
                    if updated != status { self.settingsManager.speechModelStatus = updated }
                }
                await MainActor.run {
                    guard load == self.speechModelLoad else { return }
                    self.settingsManager.speechModelStatus = .ready
                    self.logger?.log("Transcription provider ready: \(provider.displayName)", level: .info)
                    if needsDownload { self.notificationManager?.showModelDownloaded() }
                    if (self.coordinator?.phase ?? .ready) == .ready {
                        self.menuBarIconManager?.playLaunchTransition()
                    }
                }
            } catch {
                await MainActor.run {
                    guard load == self.speechModelLoad else { return }
                    self.settingsManager.speechModelStatus = .failed(error.localizedDescription)
                    self.logger?.log("Failed to prepare transcription provider: \(error)", level: .error)
                    self.notificationManager?.showAppInitializationError("Failed to prepare transcription provider")
                    if (self.coordinator?.phase ?? .ready) == .ready {
                        self.menuBarIconManager?.showErrorState()
                    }
                }
            }
        }
    }

    /// The Retry button in Settings; the same load ⌥L retries with.
    private func retryTranscriptionProvider() {
        guard speechModel == .failed else { return }
        startTranscriptionProvider()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: MarkView.slotWidth)

        if let button = statusItem?.button {
            button.action = #selector(menuBarClicked)
            button.target = self
        }

        menuBarIconManager = MainActor.assumeIsolated { MenuBarIconManager(statusItem: statusItem!) }
        setupQuickControls()
    }

    private func setupQuickControls() {
        let view = QuickControlsView(model: quickControls, settings: settingsManager, history: .shared)

        let popover = NSPopover()
        popover.behavior = .transient
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.delegate = self
        quickControlsPopover = popover
    }

    // MARK: - Event Handlers
    @objc private func menuBarClicked() {
        if quickControlsPopover?.isShown == true { closeQuickControls() } else { showQuickControls() }
    }

    private func showQuickControls() {
        guard let button = statusItem?.button, let popover = quickControlsPopover else { return }
        quickControls.openedAt = Date()
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: NSRectEdge.minY)

        // Key, so ⌘Q, ⌘, and Tab work. Not activated: a pending paste goes to the frontmost app.
        let window = popover.contentViewController?.view.window
        window?.makeKey()
        // Otherwise Quit is focused first and Space would press it.
        DispatchQueue.main.async { window?.makeFirstResponder(nil) }

        removeOutsideClickMonitor()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.quickControlsPopover?.isShown == true { self?.closeQuickControls() }
        }
    }

    private func closeQuickControls() {
        quickControlsPopover?.performClose(nil)
    }

    private static let keyboardHandoff = Duration.milliseconds(50)

    /// A shown panel has the keyboard, so a simulated ⌘C or ⌘V would land in it.
    private func closeQuickControlsForKeystroke() -> Bool {
        guard let popover = quickControlsPopover, popover.isShown else { return false }
        popover.animates = false
        popover.close()
        return true
    }

    /// Also covers the closes AppKit does itself, such as Esc.
    func popoverWillClose(_ notification: Notification) {
        removeOutsideClickMonitor()
    }

    private func removeOutsideClickMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    // MARK: - Actions
    private func setupCoordinator() {
        MainActor.assumeIsolated {
            guard let pasteManager, let recorder = audioRecorder,
                  let icon = menuBarIconManager, let notifications = notificationManager else { return }
            let settings = settingsManager
            let cleanup = TextCleanup(backend: CleanupBackendFactory.make())
            let voices = readAloudVoices
            let speech = voices.speech
            speech.playbackRate = settings.readAloudSettings.playbackRate
            let reader = SelectionReader()
            textCleanup = cleanup
            readAloud = speech

            let services = ActionServices(
                speechModel: { [weak self] in self?.speechModel ?? .loading },
                retrySpeechModel: { [weak self] in self?.startTranscriptionProvider() },
                startCapture: { try recorder.startRecording() },
                stopCapture: { recorder.stopRecording() },
                transcribe: { [weak self] url in
                    guard let provider = self?.transcriptionProvider else { throw CancellationError() }
                    return try await provider.transcribe(audioFileURL: url)
                },
                discardAudio: { try? FileManager.default.removeItem(at: $0) },
                dictationCleanupEnabled: { settings.cleanDictation },
                accessibilityGranted: { AXIsProcessTrusted() },
                instructAvailable: { settings.cleanupModel != nil || cleanup.isAvailable },
                readSelection: { [weak self] in
                    if self?.closeQuickControlsForKeystroke() == true { try? await Task.sleep(for: Self.keyboardHandoff) }
                    return await reader.readSelection()?.text
                },
                speak: { speech.speak($0, completion: $1) },
                stopSpeech: { speech.stop() },
                frontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
                paste: { [weak self] text, done in
                    let paste = {
                        pasteManager.pasteText(text) { success in
                            DispatchQueue.main.async { MainActor.assumeIsolated { done(success) } }
                        }
                    }
                    guard self?.closeQuickControlsForKeystroke() == true else { return paste() }
                    Task { @MainActor in
                        try? await Task.sleep(for: Self.keyboardHandoff)
                        paste()
                    }
                },
                copyToClipboard: { text in
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                },
                record: { record in
                    switch record {
                    case .dictation(let text, let audio, let original):
                        if let original {
                            HistoryManager.shared.add(text, kind: .dictation, audioFileName: audio, originalText: original)
                        } else {
                            HistoryManager.shared.addTranscription(text, audioFileName: audio)
                        }
                    case .cleanup(let text, let original):
                        HistoryManager.shared.add(text, kind: .cleanup, originalText: original)
                    case .readAloud(let text):
                        HistoryManager.shared.add(text, kind: .readAloud)
                    }
                },
                prepareVoice: {
                    let selection = settings.readAloudVoice
                    return { loading in await voices.prepare(selection, loading: loading) }
                },
                skipSpeech: { speech.skip() },
                prepareCleanup: { _ in
                    let backend: CleanupGenerating
                    if let model = settings.cleanupModel { backend = LocalCleanupBackend(baseURL: settings.cleanupBaseURL, model: model) }
                    else { backend = CleanupBackendFactory.make() }
                    let instructions = settings.cleanupPrompt
                    return { text in try await cleanup.clean(text, instructions: instructions, backend: backend) }
                }
            )

            let feedback = MenuBarFeedback(
                icon: icon,
                notifications: notifications,
                currentPhase: { [weak self] in self?.coordinator?.phase ?? .ready },
                speechModel: { [weak self] in self?.speechModel ?? .loading },
                onModelLoading: { [weak self] in
                    guard let settings = self?.settingsManager, case .loading = settings.speechModelStatus else { return }
                    settings.speechModelStatus = .loading(retryHint: true)
                }
            )
            let coordinator = ActionCoordinator(services: services, feedback: feedback)
            coordinator.onReadAloudActivityChanged = { [weak voices] active in
                voices?.updateReadActivity(active)
            }
            speech.onPlaybackChanged = { [weak coordinator] status in
                coordinator?.updateReadAloudPlayback(status)
            }
            coordinator.onReadAloudPlaybackChanged = { [weak self] in
                self?.quickControls.readAloudPlayback = $0
            }
            #if !DEBUG
            coordinator.onIdleChanged = { AppUpdates.shared.setIdle($0) }
            #endif
            self.coordinator = coordinator
        }
    }

    // MARK: - Window Management

    /// Entry point for the app menu’s Settings command.
    func showSettings() {
        openSettingsWindow()
    }

    /// Brings the one Settings window forward.
    private func openSettingsWindow() {
        logger?.log("Opening settings window", level: .info)
        closeQuickControls()

        let isNew = settingsWindow == nil
        if isNew {
            let model = SettingsModel(settings: settingsManager)
            let hostingController = NSHostingController(
                rootView: SettingsWindowView(model: model, settings: settingsManager, permissions: permissionManager,
                                             voices: MainActor.assumeIsolated { readAloudVoices },
                                             onRetrySpeechModel: { [weak self] in self?.retryTranscriptionProvider() })
            )
            // The default options would size the window to the page; bridging adds the sidebar button and title.
            hostingController.sizingOptions = [.minSize]
            hostingController.sceneBridgingOptions = [.toolbars, .title]

            // The toolbar isn't bridged into a window made with NSWindow(contentViewController:).
            let window = SettingsWindow(contentRect: .zero,
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.onToggleSidebar = { model.toggleSidebar() }
            window.isReleasedWhenClosed = false
            window.contentViewController = hostingController
            window.setContentSize(NSSize(width: 760, height: 560))
            window.center()
            window.delegate = self
            settingsModel = model
            settingsWindow = window
            settingsWindowController = NSWindowController(window: window)
        }

        NSApp.setActivationPolicy(.regular)
        settingsWindowController?.showWindow(nil)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI focuses a page's first text field, where stray typing could trim history.
        if isNew {
            DispatchQueue.main.async { [weak self] in self?.settingsWindow?.makeFirstResponder(nil) }
        }
    }

    private func dismissIfNoWindows() {
        let hasVisibleTitledWindow = NSApp.windows.contains {
            $0.isVisible && $0.styleMask.contains(.titled)
        }
        if !hasVisibleTitledWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Window Delegate
    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === settingsWindow else { return }
        settingsModel?.endShortcutCapture()
        settingsModel = nil
        settingsWindow = nil
        settingsWindowController = nil
    }

    // MARK: - Settings Handler
    private func handleSettingsChanged() {
        logger?.log("Settings changed, swapping transcription provider", level: .info)
        hotkeyManager?.refreshHotkeyConfiguration()

        speechModelLoad += 1
        settingsManager.speechModelStatus = .loading(retryHint: false)
        Task { [weak self] in
            guard let self else { return }
            await self.transcriptionProvider?.teardown()
            self.transcriptionProvider = TranscriptionProviderFactory.make(
                id: settingsManager.transcriptionProviderID
            )
            self.startTranscriptionProvider()
        }
    }

    // MARK: - Cleanup
    private func cleanup() {
        MainActor.assumeIsolated {
            coordinator?.shutDown()
            readAloudVoices.cancelPreparation()
        }
        // History writes are queued on the main queue; let them land before exit.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        Task { await transcriptionProvider?.teardown() }
        if let readAloud { Task { @MainActor in await readAloud.teardown() } }
        if let textCleanup { Task { @MainActor in await textCleanup.shutDown() } }
        closeQuickControls()
        settingsWindow?.close()
        NotificationCenter.default.removeObserver(self)
        logger?.log("App terminating")
    }
}
