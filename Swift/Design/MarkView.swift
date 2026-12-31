import AppKit

/// The menu-bar mark: `MarkLayers` in a fixed slot, colored to match native menu-bar icons.
final class MarkView: NSView {
    static let slotWidth: CGFloat = 24
    static let badgeWidth: CGFloat = 8

    private let mark: MarkLayers
    private let badge: CATextLayer?
    private var observer: NSObjectProtocol?

    var state: MarkState? { mark.state }
    var contentLayer: CALayer? { mark.contentLayer }
    var width: CGFloat { Self.slotWidth + (badge == nil ? 0 : Self.badgeWidth) }

    init(badge: String? = nil,
         reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        mark = MarkLayers(reducesMotion: reducesMotion)
        self.badge = badge.map { text in
            let layer = CATextLayer()
            layer.string = text
            layer.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
            layer.fontSize = 9
            layer.alignmentMode = .center
            layer.bounds = CGRect(x: 0, y: 0, width: 8, height: 11)
            return layer
        }
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        mark.ink.isGeometryFlipped = true
        mark.ink.setAffineTransform(CGAffineTransform(scaleX: 0.8, y: 0.8))
        layer?.addSublayer(mark.ink)
        self.badge.map { layer?.addSublayer($0) }
        applyInk()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.mark.rebuild() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        observer.map { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    func show(_ state: MarkState, fading: Bool = true) {
        mark.show(state, fading: fading)
    }

    func resolveLoadingToRest() {
        mark.resolveLoadingToRest()
    }

    // MARK: - View

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        mark.transaction {
            let lead = width - Self.slotWidth
            mark.ink.position = CGPoint(x: lead + Self.slotWidth / 2, y: bounds.midY)
            badge?.position = CGPoint(x: 6, y: bounds.midY)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        applyScale()
        mark.rebuild()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyInk()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyScale()
    }

    // MARK: - Ink

    private func applyInk() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = CGColor(gray: dark ? 1 : 0, alpha: 1)
        // AppKit draws template icons slightly translucent: 0.90 on dark bars, 0.85 on light.
        let opacity: Float = dark ? 0.9 : 0.85
        mark.transaction {
            mark.setInk(color, opacity: opacity)
            badge?.foregroundColor = color.copy(alpha: CGFloat(opacity))
        }
    }

    private func applyScale() {
        let scale = window?.backingScaleFactor ?? 2
        mark.transaction {
            mark.setContentsScale(scale)
            badge?.contentsScale = scale
        }
    }
}
