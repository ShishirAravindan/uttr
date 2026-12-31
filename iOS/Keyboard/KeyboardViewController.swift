import Combine
import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
    /// Kept for the life of the process, so the model loads once however often iOS
    /// recreates the keyboard.
    private static var speechModel: PhoneSpeechModel?

    private let model = KeyboardModel()
    private var session: DictationSession?
    private var microphone: WebMicrophone?
    private var speech: PhoneSpeechModel?
    private var history: HistoryManager?
    private var host: UIHostingController<KeyboardScreen>?
    private var height: NSLayoutConstraint?
    private var reportedLoad = false
    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        let height = view.heightAnchor.constraint(equalToConstant: 260)
        height.priority = .init(999)
        height.isActive = true
        self.height = height
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        start()
        readField()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session?.disappear()
        microphone?.tearDown()
        PhoneSpeechModel.willSuspend()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // 260 pt matches Apple's keyboard with its suggestion bar on a 4.7-inch iPhone,
        // so the page behind doesn't jump when switching.
        let isShort = traitCollection.verticalSizeClass == .compact
        height?.constant = isShort ? 170 : 260
        if model.isShort != isShort { model.isShort = isShort }
        // Reliable only once the keyboard is on screen.
        if model.showsGlobe != needsInputModeSwitchKey { model.showsGlobe = needsInputModeSwitchKey }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        readField()
    }

    // MARK: - Session

    private func start() {
        let choice = SharedStore.model
        if Self.speechModel?.choice != choice { Self.speechModel = PhoneSpeechModel(choice) }
        let speech = Self.speechModel!
        self.speech = speech

        let microphone = WebMicrophone()
        self.microphone = microphone
        let session = DictationSession(microphone: microphone, model: speech)
        session.deliver = { [weak self] in self?.insertDictation($0) }
        // Opens the file afresh: the app may have changed it, and the keyboard may be gone by now.
        session.save = { [model] text in
            SharedStore.makeHistory().add(text, kind: .dictation)
            model.lastResult = TranscriptionEntry(text: text)
        }
        session.onListeningChanged = { [weak self] listening in
            self?.haptic.impactOccurred(intensity: listening ? 1 : 0.6)
        }
        self.session = session

        if hasFullAccess {
            SharedStore.keyboardSeen = Date()
            let history = SharedStore.makeHistory()
            self.history = history
            history.$transcriptions
                .map { QuickControls.lastResult(in: $0) }
                .assign(to: &model.$lastResult)
        }
        model.openedAt = Date()
        show(session)

        let reason = blockedReason(choice)
        if reason == nil { microphone.attach(to: view) }
        haptic.prepare()
        session.appear(blocked: reason)
        observeReports(session)
    }

    private func blockedReason(_ choice: PhoneModel) -> String? {
        guard hasFullAccess else {
            return "Turn on Allow Full Access: Settings → Apps → uttr → Keyboards"
        }
        return SharedStore.isDownloaded(choice) ? nil : "Open uttr to download the speech model"
    }

    private func show(_ session: DictationSession) {
        host?.willMove(toParent: nil)
        host?.view.removeFromSuperview()
        host?.removeFromParent()

        let keys = KeyboardKeys(
            insert: { [weak self] in self?.textDocumentProxy.insertText($0) },
            deleteBackward: { [weak self] in self?.textDocumentProxy.deleteBackward() },
            moveCursor: { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) },
            configureGlobe: { [weak self] button in
                guard let self else { return }
                button.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            }
        )
        let host = UIHostingController(rootView: KeyboardScreen(session: session, model: model, keys: keys))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        self.host = host
    }

    private func readField() {
        let key = textDocumentProxy.returnKeyType ?? .default
        if model.returnKey != key { model.returnKey = key }
        // Some fields ask for a dark keyboard in a light app.
        overrideUserInterfaceStyle = textDocumentProxy.keyboardAppearance == .dark ? .dark : .unspecified
    }

    private func insertDictation(_ text: String) {
        let proxy = textDocumentProxy
        proxy.insertText(Insertion.text(text, after: proxy.documentContextBeforeInput))
    }

    // MARK: - Measurements

    private var reports: AnyCancellable?

    private func observeReports(_ session: DictationSession) {
        reports = session.$phase.sink { [weak self] phase in
            guard let self, hasFullAccess else { return }
            switch phase {
            case .delivered: report(error: nil)
            case .failed(let message): report(error: message)
            default: break
            }
        }
    }

    private func report(error: String?) {
        guard let speech, let microphone else { return }
        SharedStore.report = DictationReport(
            model: speech.choice.name,
            microphoneSeconds: microphone.startSeconds,
            spokenSeconds: microphone.lastSeconds,
            loadSeconds: reportedLoad ? nil : speech.loadSeconds,
            transcribeSeconds: error == nil ? speech.transcribeSeconds : nil,
            memoryMB: ProcessMemory.usedMB,
            memoryLeftMB: ProcessMemory.leftMB,
            error: error
        )
        if speech.loadSeconds != nil { reportedLoad = true }
    }
}

private struct KeyboardScreen: View {
    @ObservedObject var session: DictationSession
    let model: KeyboardModel
    let keys: KeyboardKeys

    var body: some View {
        KeyboardView(phase: session.phase, model: model, keys: keys, onPress: session.press)
    }
}
