import AppKit

/// The mark stays inside its slot, moves only when it may, and never ends up invisible.
/// Builds the view without a window, so nothing appears on screen.
@main
struct MarkTests {
    @MainActor static func main() {
        let moving: Set<MarkState> = [.listening, .rewriting, .speaking, .loading, .delivered, .clipboard, .failed]
        // The 24×22 pt slot in the mark's 20-unit box, which is drawn at 0.8.
        let slot = CGRect(x: -5, y: -3.75, width: 30, height: 27.5)
        // The Debug "D" ends this far left of the box.
        let badgeEdge: CGFloat = -2.5

        func view(still: Bool) -> MarkView { MarkView(reducesMotion: { still }) }
        func animated(_ layer: CALayer) -> Bool {
            !(layer.animationKeys() ?? []).isEmpty || (layer.sublayers ?? []).contains(where: animated)
        }
        func check(_ rect: CGRect, _ label: String) {
            precondition(slot.contains(rect), "\(label) leaves the slot: \(rect)")
            precondition(rect.minX > badgeEdge, "\(label) reaches the Debug badge: \(rect)")
        }

        for state in MarkState.allCases {
            let live = view(still: false)
            live.show(state, fading: false)
            precondition(animated(live.contentLayer!) == moving.contains(state), "\(state) motion")
            check(extent(live.contentLayer!), "\(state)")

            let still = view(still: true)
            still.show(.rest)
            still.show(state)
            precondition(!animated(still.contentLayer!.superlayer!), "\(state) animates under Reduce Motion")
            check(extent(still.contentLayer!), "still \(state)")
        }

        // The bounds above follow the animations, not just the resting layers.
        let sweeping = view(still: false), parked = view(still: true)
        sweeping.show(.rewriting, fading: false)
        parked.show(.rewriting)
        precondition(extent(sweeping.contentLayer!).width > extent(parked.contentLayer!).width + 5)

        // Loading resolves in place, so there is no blank frame.
        let launching = view(still: false)
        launching.show(.loading, fading: false)
        let loading = launching.contentLayer!
        launching.resolveLoadingToRest()
        precondition(launching.state == .rest && launching.contentLayer === loading && animated(loading))
        check(extent(loading), "launch")

        // Showing the same state again keeps its motion running.
        let repeated = view(still: false)
        repeated.show(.loading)
        let first = repeated.contentLayer
        repeated.show(.loading)
        precondition(repeated.contentLayer === first)

        // Animations come back after the item leaves a window and returns. The window is never shown.
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 24, height: 22),
                              styleMask: .borderless, backing: .buffered, defer: true)
        let moved = view(still: false)
        window.contentView!.addSubview(moved)
        moved.show(.speaking, fading: false)
        moved.removeFromSuperview()
        func strip(_ layer: CALayer) {
            layer.removeAllAnimations()
            layer.sublayers?.forEach(strip)
        }
        strip(moved.contentLayer!)
        window.contentView!.addSubview(moved)
        precondition(animated(moved.contentLayer!), "motion lost on reattaching")

        // Reduce Motion applies as soon as it changes.
        var reduce = false
        let watching = MarkView(reducesMotion: { reduce })
        watching.show(.loading, fading: false)
        for still in [true, false] {
            reduce = still
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            precondition(animated(watching.contentLayer!) != still, "Reduce Motion change ignored")
        }

        // However quickly states change, the newest is the one left visible.
        func settled(_ view: MarkView, _ state: MarkState) {
            let current = view.contentLayer!
            precondition(view.state == state && current.opacity == 1)
            for other in current.superlayer!.sublayers! where other !== current {
                precondition(other.opacity == 0, "stale mark left visible")
            }
        }
        let busy = view(still: false)
        for state in [MarkState.rest, .loading, .transcribing, .failed, .rest] { busy.show(state) }
        settled(busy, .rest)
        Thread.sleep(forTimeInterval: 0.3)
        busy.show(.delivered)
        settled(busy, .delivered)
        busy.show(.clipboard)
        busy.show(.speaking)
        settled(busy, .speaking)

        print("Mark tests passed")
    }

    // MARK: - Where a layer can draw

    /// Everything `layer` and its children cover, in its own coordinates, across their animations.
    static func extent(_ layer: CALayer) -> CGRect {
        var rect = CGRect.null
        if let shape = layer as? CAShapeLayer, let path = shape.path {
            let animatedPaths = (animation(shape, "path")?.values ?? []).map { $0 as! CGPath }
            let widths = [shape.lineWidth] + (animation(shape, "lineWidth")?.values ?? []).map { CGFloat(($0 as! NSNumber).doubleValue) }
            let outset = shape.strokeColor == nil ? 0 : widths.max()! / 2
            for p in [path] + animatedPaths {
                rect = rect.union(p.boundingBoxOfPath.insetBy(dx: -outset, dy: -outset))
            }
        }
        for child in layer.sublayers ?? [] {
            let inner = extent(child)
            guard !inner.isNull else { continue }
            let anchor = CGPoint(x: child.anchorPoint.x * child.bounds.width, y: child.anchorPoint.y * child.bounds.height)
            // Sampled finely, since an overshooting curve goes past its keyframes.
            for step in 0...200 {
                let p = Double(step) / 200
                var t = child.affineTransform()
                if let a = animation(child, "transform") {
                    t = CATransform3DGetAffineTransform(sample(a, p) { ($0 as! NSValue).caTransform3DValue })
                }
                if let a = animation(child, "transform.rotation.z") {
                    t = t.concatenating(CGAffineTransform(rotationAngle: CGFloat(number(a, p))))
                }
                var shift = CGPoint.zero
                if let a = animation(child, "transform.translation.x") { shift.x = CGFloat(number(a, p)) }
                if let a = animation(child, "transform.translation.y") { shift.y = CGFloat(number(a, p)) }
                let moved = inner.offsetBy(dx: -anchor.x, dy: -anchor.y).applying(t)
                rect = rect.union(moved.offsetBy(dx: child.position.x + shift.x, dy: child.position.y + shift.y))
            }
        }
        return rect
    }

    static func animation(_ layer: CALayer, _ key: String) -> CAKeyframeAnimation? {
        layer.animation(forKey: key) as? CAKeyframeAnimation
    }

    static func number(_ a: CAKeyframeAnimation, _ p: Double) -> Double {
        let values = a.values!.map { ($0 as! NSNumber).doubleValue }
        let (i, f) = segment(a, p)
        return values[i] + (values[i + 1] - values[i]) * f
    }

    static func sample(_ a: CAKeyframeAnimation, _ p: Double, _ value: (Any) -> CATransform3D) -> CATransform3D {
        let (i, f) = segment(a, p)
        let from = value(a.values![i]), to = value(a.values![i + 1])
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(f) }
        var result = from
        result.m11 = mix(from.m11, to.m11); result.m12 = mix(from.m12, to.m12)
        result.m21 = mix(from.m21, to.m21); result.m22 = mix(from.m22, to.m22)
        result.m41 = mix(from.m41, to.m41); result.m42 = mix(from.m42, to.m42)
        return result
    }

    /// The keyframe pair around `p` and the eased fraction between them.
    static func segment(_ a: CAKeyframeAnimation, _ p: Double) -> (Int, Double) {
        let count = a.values!.count
        let times = a.keyTimes?.map(\.doubleValue) ?? (0..<count).map { Double($0) / Double(count - 1) }
        let i = (0..<count - 1).last { times[$0] <= p }!
        let x = min(1, (p - times[i]) / (times[i + 1] - times[i]))
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        a.timingFunctions![i].getControlPoint(at: 1, values: &c1)
        a.timingFunctions![i].getControlPoint(at: 2, values: &c2)
        func bezier(_ t: Double, _ a: Float, _ b: Float) -> Double {
            3 * (1 - t) * (1 - t) * t * Double(a) + 3 * (1 - t) * t * t * Double(b) + t * t * t
        }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if bezier(mid, c1[0], c2[0]) < x { low = mid } else { high = mid }
        }
        return (i, bezier((low + high) / 2, c1[1], c2[1]))
    }
}
