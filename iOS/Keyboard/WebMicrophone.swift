import UIKit
import WebKit

/// The microphone, inside a keyboard.
///
/// iOS refuses to start an audio engine in a keyboard's process, even with Full Access.
/// A web view may record there, because WebKit captures in its own process. This keeps
/// an invisible page that opens the microphone on `start`, sends audio back as 16 kHz PCM,
/// and closes it on `stop`. The page is local and never loads anything.
///
/// Apple documents each part but not the combination, so a future iOS may stop it.
/// Adapted from github.com/stephancill/ios-keyboard-dictation; see THIRD_PARTY.md.
@MainActor
final class WebMicrophone: NSObject, DictationMicrophone {
    var onInterrupted: ((String) -> Void)?
    var onLimit: (() -> Void)?

    /// Press to first audio, for the latest recording.
    private(set) var startSeconds: Double?
    private(set) var lastSeconds = 0.0

    private let webView: WKWebView
    private var isPageReady = false
    private var isRecording = false
    private var heard = Data()
    private var pressedAt = Date()
    private var heartbeat: Timer?
    /// Numbers each recording, so audio from one that ended is never mixed into the next.
    private var take = 0

    private static let origin = URL(string: "https://keyboard.uttr.invalid/")!
    private static let startLimit = 4.0

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakHandler(self), name: "uttr")
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
    }

    /// WebKit only captures for a web view that is on screen. The microphone stays closed.
    func attach(to view: UIView) {
        view.insertSubview(webView, at: 0)
        // Microphone access needs a secure origin. This one is never fetched.
        webView.loadHTMLString(Self.page, baseURL: Self.origin)
    }

    func tearDown() {
        if isRecording { _ = stop() }
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "uttr")
        webView.removeFromSuperview()
    }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        take += 1
        heard = Data()
        startSeconds = nil
        pressedAt = Date()
        if isPageReady { openMicrophone() }
        // The page closes the microphone by itself if these stop arriving.
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
    }

    func stop() -> Data {
        isRecording = false
        heartbeat?.invalidate()
        heartbeat = nil
        webView.evaluateJavaScript("closeMicrophone(); 0")
        defer { heard = Data() }
        lastSeconds = PCM.seconds(heard)
        return heard
    }

    private func openMicrophone() {
        webView.evaluateJavaScript("openMicrophone(\(take)); 0")
    }

    private func beat() {
        guard isRecording else { return }
        webView.evaluateJavaScript("beat(); 0")
        if startSeconds == nil, Date().timeIntervalSince(pressedAt) > Self.startLimit {
            onInterrupted?("The microphone didn’t start. Tap to try again")
        }
    }

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        if type == "ready" {
            isPageReady = true
            if isRecording { openMicrophone() }
            return
        }
        guard isRecording, message["take"] as? Int == take else { return }
        switch type {
        case "audio":
            guard let text = message["data"] as? String, let data = Data(base64Encoded: text) else { return }
            if startSeconds == nil { startSeconds = Date().timeIntervalSince(pressedAt) }
            heard.append(data)
            if PCM.seconds(heard) >= PCM.longest { onLimit?() }
        case "failed":
            let name = message["reason"] as? String ?? ""
            onInterrupted?(name == "NotAllowedError" ? "Open uttr to allow the microphone"
                                                     : "Another app is using the microphone")
        case "interrupted":
            onInterrupted?("The recording was interrupted")
        default:
            break
        }
    }

    private static let page = """
    <!doctype html><html><body><script>
    const rate = \(PCM.sampleRate);
    const post = message => window.webkit.messageHandlers.uttr.postMessage(message);
    const encode = samples => {
      const bytes = new Uint8Array(samples.buffer, 0, samples.length * 2);
      return btoa(String.fromCharCode.apply(null, bytes));
    };
    let lastBeat = 0;
    let shut = () => {};
    const beat = () => { lastBeat = performance.now(); };
    const closeMicrophone = () => shut();

    const openMicrophone = async take => {
      shut();
      let closed = false, stream, context, source, processor, sink, watchdog;
      const session = navigator.audioSession;
      const end = () => {
        if (closed) return;
        closed = true;
        clearInterval(watchdog);
        if (processor) { processor.onaudioprocess = null; processor.disconnect(); }
        source?.disconnect();
        sink?.disconnect();
        stream?.getTracks().forEach(track => track.stop());
        context?.close().catch(() => {});
        try { if (session) { session.onstatechange = null; session.type = 'auto'; } } catch (_) {}
      };
      const interrupted = () => { if (!closed) { end(); post({ type: 'interrupted', take }); } };
      shut = end;
      beat();
      try {
        try { if (session) session.type = 'play-and-record'; } catch (_) {}
        stream = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true }
        });
        if (closed) { stream.getTracks().forEach(track => track.stop()); return; }
        stream.getAudioTracks()[0].onended = interrupted;
        // Made only now: a context takes audio focus, and a keyboard at rest must not.
        context = new AudioContext({ latencyHint: 'interactive' });
        await context.resume();
        if (closed) { context.close().catch(() => {}); return; }
        processor = context.createScriptProcessor(1024, 1, 1);
        sink = context.createGain();
        sink.gain.value = 0;
        source = context.createMediaStreamSource(stream);
        source.connect(processor);
        processor.connect(sink);
        sink.connect(context.destination);
        context.onstatechange = () => { if (context.state !== 'running') interrupted(); };
        if (session) session.onstatechange = () => { if (session.state === 'interrupted') interrupted(); };
        watchdog = setInterval(() => { if (performance.now() - lastBeat > 3000) interrupted(); }, 500);

        const step = context.sampleRate / rate;
        let position = 0, sum = 0, count = 0;
        processor.onaudioprocess = event => {
          const input = event.inputBuffer.getChannelData(0);
          const output = new Int16Array(Math.ceil(input.length / step) + 1);
          let written = 0;
          for (const sample of input) {
            sum += sample; count += 1; position += 1;
            if (position >= step) {
              position -= step;
              output[written++] = Math.max(-1, Math.min(1, sum / count)) * 32767;
              sum = 0; count = 0;
            }
          }
          if (written > 0) post({ type: 'audio', take, data: encode(output.subarray(0, written)) });
        };
      } catch (error) {
        if (closed) return;
        end();
        post({ type: 'failed', take, reason: error.name });
      }
    };
    window.addEventListener('pagehide', () => shut());
    post({ type: 'ready' });
    </script></body></html>
    """
}

extension WebMicrophone: WKUIDelegate, WKNavigationDelegate {
    /// Skips WebKit's own prompt. The app's microphone permission still decides.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isPageReady = false
        if isRecording { onInterrupted?("The recording was interrupted") }
        webView.loadHTMLString(Self.page, baseURL: Self.origin)
    }
}

/// `WKUserContentController` keeps its handler alive, which would keep the keyboard alive.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebMicrophone?
    init(_ target: WebMicrophone) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { target?.receive(message.body) }
    }
}
