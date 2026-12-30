import AppKit

/// The menu-bar mark. Core Animation gets each state's motion once, so the app does no per-frame work.
///
/// Layers: `ink` (scale and tint) holds one content layer per shown state, which carries the fade.
final class MarkView: NSView {
    static let slotWidth: CGFloat = 24
    static let badgeWidth: CGFloat = 8

    private struct Content {
        let state: MarkState
        let layer: CALayer
        /// When the state's motion began, kept so rebuilding doesn't replay it.
        var start: CFTimeInterval
        let fadeStart: CFTimeInterval
        let fadeDuration: CFTimeInterval
    }

    private let fadeKey = "fade"
    private let ink = CALayer()
    private let badge: CATextLayer?
    private let reducesMotion: () -> Bool
    private var content: Content?
    private var observer: NSObjectProtocol?

    var state: MarkState? { content?.state }
    var contentLayer: CALayer? { content?.layer }
    var width: CGFloat { Self.slotWidth + (badge == nil ? 0 : Self.badgeWidth) }

    init(badge: String? = nil,
         reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reducesMotion = reducesMotion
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
        ink.isGeometryFlipped = true
        ink.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        ink.setAffineTransform(CGAffineTransform(scaleX: 0.8, y: 0.8))
        layer?.addSublayer(ink)
        self.badge.map { layer?.addSublayer($0) }
        applyInk()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        observer.map { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    // MARK: - State

    /// Changes what is shown. With `fading`, the old symbol fades out before the new one fades in.
    func show(_ state: MarkState, fading: Bool = true) {
        guard state != content?.state else { return }
        let now = now()
        var fadeStart = now
        var fadeDuration: CFTimeInterval = 0

        if fading && !reducesMotion() {
            if let old = content {
                let shown = visibility(of: old, at: now)
                if shown < 0.05 {
                    // Not on screen yet: take its place, leaving any fade-out to finish.
                    fadeStart = max(now, old.fadeStart)
                    fadeDuration = old.fadeDuration
                    transaction { old.layer.removeFromSuperlayer() }
                } else {
                    fadeOut(old.layer, from: shown, at: now)
                    fadeStart = now + 0.15 * shown
                    fadeDuration = 0.15
                }
            } else {
                fadeDuration = 0.2
            }
        } else {
            removeAllContent()
        }

        install(state, start: fadeStart, fadeStart: fadeStart, fadeDuration: fadeDuration)
    }

    /// Loading becomes rest without a blank frame: the outer dots turn into the eyes.
    func resolveLoadingToRest() {
        let now = now()
        guard var current = content, current.state == .loading, !reducesMotion(),
              visibility(of: current, at: now) >= 0.05 else {
            show(.rest)
            return
        }
        let dots = (current.layer.sublayers ?? []).dropFirst().map { dot -> (y: CGFloat, alpha: Float) in
            let shown = dot.presentation() ?? dot
            let lift = shown.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
            return (MarkGeometry.dotY + lift, shown.opacity)
        }
        transaction {
            current.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            addLaunch(to: current.layer, from: dots, at: now)
        }
        current = Content(state: .rest, layer: current.layer, start: now,
                          fadeStart: current.fadeStart, fadeDuration: current.fadeDuration)
        content = current
        applyInk()
        applyScale()
    }

    private func install(_ state: MarkState, start: CFTimeInterval,
                         fadeStart: CFTimeInterval, fadeDuration: CFTimeInterval) {
        let container = box()
        transaction {
            build(state, in: container, at: start)
            ink.addSublayer(container)
            if fadeDuration > 0 {
                animate(container, "opacity", [0, 1], duration: fadeDuration, at: fadeStart,
                        timing: .easeInEaseOut, key: fadeKey)
            }
        }
        content = Content(state: state, layer: container, start: start,
                          fadeStart: fadeStart, fadeDuration: fadeDuration)
        applyInk()
        applyScale()
    }

    private func visibility(of content: Content, at time: CFTimeInterval) -> Double {
        guard content.fadeDuration > 0 else { return 1 }
        return min(1, max(0, (time - content.fadeStart) / content.fadeDuration))
    }

    private func fadeOut(_ old: CALayer, from opacity: Double, at time: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.sublayers?.filter { $0 !== old }.forEach { $0.removeFromSuperlayer() }
        CATransaction.setCompletionBlock { [weak self] in self?.transaction { old.removeFromSuperlayer() } }
        old.removeAnimation(forKey: fadeKey)
        old.opacity = 0
        animate(old, "opacity", [opacity, 0], duration: 0.15 * opacity, at: time,
                timing: .easeInEaseOut, key: fadeKey)
        CATransaction.commit()
    }

    private func removeAllContent() {
        transaction { ink.sublayers?.forEach { $0.removeFromSuperlayer() } }
    }

    /// Core Animation can drop animations while a layer is out of a window.
    private func rebuild() {
        guard let current = content else { return }
        let time = now()
        // Keep a first appearance that hasn't finished.
        let fading = !reducesMotion() && time < current.fadeStart + current.fadeDuration
        removeAllContent()
        install(current.state, start: current.start,
                fadeStart: current.fadeStart, fadeDuration: fading ? current.fadeDuration : 0)
    }

    private func now() -> CFTimeInterval {
        ink.convertTime(CACurrentMediaTime(), from: nil)
    }

    // MARK: - View

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        transaction {
            let lead = width - Self.slotWidth
            ink.position = CGPoint(x: lead + Self.slotWidth / 2, y: bounds.midY)
            badge?.position = CGPoint(x: 6, y: bounds.midY)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        rebuild()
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

    private var inkColor: CGColor {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return CGColor(gray: dark ? 1 : 0, alpha: 1)
    }

    private func applyInk() {
        let color = inkColor
        transaction {
            // AppKit draws template icons slightly translucent: 0.90 on dark bars, 0.85 on light.
            ink.opacity = color.components?.first == 1 ? 0.9 : 0.85
            badge?.foregroundColor = color.copy(alpha: CGFloat(ink.opacity))
            recolor(ink, color)
        }
    }

    private func recolor(_ layer: CALayer, _ color: CGColor) {
        if let shape = layer as? CAShapeLayer {
            if shape.strokeColor != nil { shape.strokeColor = color }
            if shape.fillColor != nil { shape.fillColor = color }
        }
        layer.sublayers?.forEach { recolor($0, color) }
    }

    private func applyScale() {
        let scale = window?.backingScaleFactor ?? 2
        func apply(_ layer: CALayer) {
            layer.contentsScale = scale
            layer.sublayers?.forEach(apply)
        }
        transaction { layer.map(apply) }
    }

    // MARK: - Drawing

    private func build(_ state: MarkState, in container: CALayer, at start: CFTimeInterval) {
        let still = reducesMotion()
        let add = container.addSublayer

        switch state {
        case .rest:
            face().forEach(add)

        case .listening:
            let tilt = box(anchor: CGPoint(x: 10, y: 11), face())
            tilt.setAffineTransform(CGAffineTransform(rotationAngle: radians(-13)))
            let shell = box(anchor: .zero, [tilt])
            shell.setAffineTransform(CGAffineTransform(translationX: 1.35, y: 1.1).scaledBy(x: 0.865, y: 0.865))
            add(shell)
            guard !still else { return }
            animate(tilt, "transform", [pose(), pose(degrees: -17, lift: -0.5), pose(degrees: -13)],
                    times: [0, 0.68, 1], duration: 0.48, at: start, timing: .easeOut)
            animate(shell, "opacity", [1, 0.45, 1], duration: 2.2, at: start, timing: .easeInEaseOut, loops: true)

        case .transcribing:
            add(stroke(MarkGeometry.clock, width: 1.9))

        case .rewriting:
            let u = box(face())
            u.opacity = 0.46
            add(u)
            let caret = stroke(MarkGeometry.caret, width: 1.65)
            add(caret)
            guard !still else { return }
            animate(caret, "transform.translation.x", [-9.5, 9.5, 9.5],
                    times: [0, 0.9, 1], duration: 2, at: start, timing: .easeInEaseOut, loops: true)
            animate(caret, "opacity", [0, 1, 1, 0, 0],
                    times: [0, 0.1, 0.8, 0.9, 1], duration: 2, at: start, timing: .easeInEaseOut, loops: true)

        case .speaking:
            let small = box(anchor: .zero, face())
            small.setAffineTransform(CGAffineTransform(translationX: -1.4, y: 2.4).scaledBy(x: 0.75, y: 0.75))
            let drift = box(anchor: CGPoint(x: 6.1, y: 10.65), [small])
            let shift = box(anchor: .zero, [drift])
            shift.setAffineTransform(CGAffineTransform(translationX: -1.25, y: 0))
            add(shift)
            if !still {
                animate(drift, "transform.translation.y", [0, -0.75, 0],
                        duration: 2.6, at: start, timing: .easeInEaseOut, loops: true)
                animate(drift, "transform.rotation.z", [0, radians(3), 0],
                        duration: 2.6, at: start, timing: .easeInEaseOut, loops: true)
            }
            for (i, path) in MarkGeometry.arcs.enumerated() {
                let arc = stroke(path, width: 1.4)
                arc.opacity = still ? 0.85 : 0.22
                let holder = box(anchor: .zero, [arc])
                holder.setAffineTransform(CGAffineTransform(translationX: 1.25, y: 0))
                add(holder)
                guard !still else { continue }
                // The later arcs rest at their model opacity until their turn.
                let begin = start + 0.19 * Double(i)
                animate(arc, "opacity", [0.18, 0.93, 0.18, 0.18], times: [0, 0.4, 0.9, 1],
                        duration: 1.85, at: begin, timing: .easeInEaseOut, loops: true, fill: i == 0)
                animate(arc, "transform.translation.x", [0, 0.35, 0, 0], times: [0, 0.4, 0.9, 1],
                        duration: 1.85, at: begin, timing: .easeInEaseOut, loops: true, fill: i == 0)
            }

        case .loading:
            let bowl = stroke(MarkGeometry.bowl, width: 2.4)
            bowl.opacity = 0.68
            add(bowl)
            for (i, x) in MarkGeometry.dotX.enumerated() {
                let dot = dot(x: x, y: MarkGeometry.dotY)
                add(dot)
                guard !still else { continue }
                // Starting a period early puts every dot mid-cycle from the first frame.
                let begin = start - 1.35 + 0.16 * Double(i)
                animate(dot, "opacity", [0.3, 1, 0.3, 0.3], times: [0, 0.3, 0.6, 1],
                        duration: 1.35, at: begin, timing: .easeInEaseOut, loops: true)
                animate(dot, "transform.translation.y", [0, -1, 0, 0], times: [0, 0.3, 0.6, 1],
                        duration: 1.35, at: begin, timing: .easeInEaseOut, loops: true)
            }

        case .delivered:
            let disc = fill(MarkGeometry.tickDisc)
            add(disc)
            guard !still else { return }
            animate(disc, "transform", [pose(scale: 0.7), pose()], duration: 0.36, at: start,
                    timing: CAMediaTimingFunction(controlPoints: 0.3, 1.7, 0.5, 1))

        case .clipboard:
            add(stroke(MarkGeometry.clipFrame, width: 1.9))
            let inside = stroke(MarkGeometry.clipInside, width: 1.9)
            add(inside)
            guard !still else { return }
            animate(inside, "opacity", [0.1, 1, 1], times: [0, 0.7, 1], duration: 0.52, at: start, timing: .easeOut)
            animate(inside, "transform.translation.y", [-3, 0.55, 0],
                    times: [0, 0.7, 1], duration: 0.52, at: start, timing: .easeOut)

        case .failed:
            let warning = box(anchor: CGPoint(x: 10, y: 9.9), [
                stroke(MarkGeometry.triangle, width: 1.75),
                stroke(MarkGeometry.exclamationStem, width: 1.9),
                stroke(MarkGeometry.exclamationDot, width: 1.9)
            ])
            add(warning)
            guard !still else { return }
            animate(warning, "transform", [pose(scale: 0.78), pose(scale: 1.06), pose()],
                    times: [0, 0.65, 1], duration: 0.46, at: start, timing: .easeOut)
            animate(warning, "opacity", [0.4, 1, 1], times: [0, 0.65, 1], duration: 0.46, at: start, timing: .easeOut)
        }
    }

    /// Continuous Smile: from wherever the three loading dots are to the face at rest.
    private func addLaunch(to container: CALayer, from dots: [(y: CGFloat, alpha: Float)], at start: CFTimeInterval) {
        let parts = face()
        parts.forEach(container.addSublayer)
        guard dots.count == 3 else { return }
        let easeOut = CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1)
        animate(parts[0], "opacity", [0.68, 1], duration: 0.38, at: start, timing: easeOut)
        animate(parts[0], "lineWidth", [2.4, MarkGeometry.bowlWidth], duration: 0.38, at: start, timing: easeOut)
        for (eye, side) in zip(parts.dropFirst(), 0...1) {
            let from = dots[side * 2]
            animate(eye, "path", [
                MarkGeometry.eye(x: MarkGeometry.dotX[side * 2], y: from.y, growth: 0.001),
                MarkGeometry.eye(x: MarkGeometry.eyeX[side])
            ], duration: 0.38, at: start, timing: easeOut)
            animate(eye, "opacity", [from.alpha, 1], duration: 0.38, at: start, timing: easeOut)
        }
        let middle = dot(x: MarkGeometry.dotX[1], y: dots[1].y)
        middle.opacity = 0
        container.addSublayer(middle)
        animate(middle, "opacity", [dots[1].alpha, dots[1].alpha], duration: 0.38 / 2.6, at: start, timing: .linear)
        animate(middle, "transform", [pose(), pose(scale: 0.001)], duration: 0.38 / 2.6, at: start, timing: .linear)
    }

    // MARK: - Layers

    /// A 20-unit layer whose transforms turn about `anchor`.
    private func place<Layer: CALayer>(_ layer: Layer, anchor: CGPoint) -> Layer {
        layer.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        layer.anchorPoint = CGPoint(x: anchor.x / 20, y: anchor.y / 20)
        layer.position = anchor
        return layer
    }

    private func box(anchor: CGPoint = CGPoint(x: 10, y: 10), _ children: [CALayer] = []) -> CALayer {
        let layer = place(CALayer(), anchor: anchor)
        children.forEach(layer.addSublayer)
        return layer
    }

    private func stroke(_ path: CGPath, width: CGFloat) -> CAShapeLayer {
        let layer = place(CAShapeLayer(), anchor: CGPoint(x: 10, y: 10))
        layer.path = path
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.fillColor = nil
        layer.strokeColor = inkColor
        return layer
    }

    private func fill(_ path: CGPath, anchor: CGPoint = CGPoint(x: 10, y: 10)) -> CAShapeLayer {
        let layer = place(CAShapeLayer(), anchor: anchor)
        layer.path = path
        layer.fillColor = inkColor
        return layer
    }

    private func dot(x: CGFloat, y: CGFloat) -> CAShapeLayer {
        fill(MarkGeometry.dot(x: x, y: y, radius: MarkGeometry.dotRadius), anchor: CGPoint(x: x, y: y))
    }

    private func face() -> [CAShapeLayer] {
        [stroke(MarkGeometry.bowl, width: MarkGeometry.bowlWidth)]
            + MarkGeometry.eyeX.map { stroke(MarkGeometry.eye(x: $0), width: MarkGeometry.eyeWidth) }
    }

    // MARK: - Animation

    private func transaction(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    /// With `fill`, the first value holds until `begin`, so motion doesn't start unseen behind a fade.
    private func animate(_ layer: CALayer, _ keyPath: String, _ values: [Any], times: [Double]? = nil,
                         duration: CFTimeInterval, at begin: CFTimeInterval,
                         timing: CAMediaTimingFunctionName, loops: Bool = false, fill: Bool = true,
                         key: String? = nil) {
        animate(layer, keyPath, values, times: times, duration: duration, at: begin,
                timing: CAMediaTimingFunction(name: timing), loops: loops, fill: fill, key: key)
    }

    private func animate(_ layer: CALayer, _ keyPath: String, _ values: [Any], times: [Double]? = nil,
                         duration: CFTimeInterval, at begin: CFTimeInterval,
                         timing: CAMediaTimingFunction, loops: Bool = false, fill: Bool = true,
                         key: String? = nil) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times?.map { NSNumber(value: $0) }
        animation.timingFunctions = Array(repeating: timing, count: values.count - 1)
        animation.duration = duration
        animation.beginTime = begin
        if loops { animation.repeatCount = .infinity }
        if fill { animation.fillMode = .backwards }
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        layer.add(animation, forKey: key ?? keyPath)
    }

    private func pose(scale: CGFloat = 1, degrees: CGFloat = 0, lift: CGFloat = 0) -> NSValue {
        let turned = CATransform3DMakeRotation(radians(degrees), 0, 0, 1)
        return NSValue(caTransform3D: CATransform3DTranslate(CATransform3DScale(turned, scale, scale, 1), 0, lift, 0))
    }

    private func radians(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }
}
