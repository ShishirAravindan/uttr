import SwiftUI
import UIKit

/// uttr's mark on the phone: the menu bar's layers at any size, in the design tokens' ink.
struct PhoneMark: UIViewRepresentable {
    let state: MarkState

    func makeUIView(context: Context) -> PhoneMarkView { PhoneMarkView() }

    func updateUIView(_ view: PhoneMarkView, context: Context) {
        if view.mark.state == .loading && state == .rest {
            view.mark.resolveLoadingToRest()
        } else {
            view.mark.show(state)
        }
    }
}

final class PhoneMarkView: UIView {
    let mark = MarkLayers(reducesMotion: { UIAccessibility.isReduceMotionEnabled })
    private var observers: [NSObjectProtocol] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(mark.ink)
        applyInk()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PhoneMarkView, _) in view.applyInk() }
        // Core Animation drops running motion while the app or the keyboard's host is away.
        observers = [UIAccessibility.reduceMotionStatusDidChangeNotification,
                     UIApplication.willEnterForegroundNotification,
                     .NSExtensionHostWillEnterForeground].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mark.rebuild() }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(bounds.width, bounds.height) / 20
        mark.transaction {
            mark.ink.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            mark.ink.position = CGPoint(x: bounds.midX, y: bounds.midY)
            mark.setContentsScale(traitCollection.displayScale * max(scale, 1))
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { mark.rebuild() }
    }

    private func applyInk() {
        let scheme: ColorScheme = traitCollection.userInterfaceStyle == .dark ? .dark : .light
        let color = UIColor(Color.textPrimary(for: scheme)).resolvedColor(with: traitCollection)
        mark.setInk(color.withAlphaComponent(1).cgColor, opacity: Float(color.cgColor.alpha))
    }
}
