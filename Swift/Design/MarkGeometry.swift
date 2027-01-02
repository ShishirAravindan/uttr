import CoreGraphics

/// What the menu-bar mark can show.
enum MarkState: String, CaseIterable {
    case rest, listening, transcribing, rewriting, speaking, loading, delivered, clipboard, failed

    var accessibilityValue: String {
        switch self {
        case .rest: return "Ready"
        case .listening: return "Listening"
        case .transcribing: return "Transcribing"
        case .rewriting: return "Rewriting"
        case .speaking: return "Reading aloud"
        case .loading: return "Loading"
        case .delivered: return "Delivered"
        case .clipboard: return "On the clipboard"
        case .failed: return "Failed"
        }
    }
}

/// Paths in a 20-unit box, y down.
enum MarkGeometry {
    static let bowlWidth: CGFloat = 2.65
    static let eyeWidth: CGFloat = 2.35
    static let dotRadius: CGFloat = 1.18
    static let dotY: CGFloat = 8.5
    static let dotX: [CGFloat] = [6.5, 10, 13.5]
    static let eyeX: [CGFloat] = [8, 13]
    static let eyeY: CGFloat = 5.8

    static let bowl: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 3, y: 5))
        p.addLine(to: CGPoint(x: 3, y: 10))
        p.addArc(center: CGPoint(x: 10, y: 10), radius: 7, startAngle: .pi, endAngle: 0, clockwise: true)
        p.addLine(to: CGPoint(x: 17, y: 5))
        return p
    }()

    /// A comma; `growth` near 0 collapses it to a dot.
    static func eye(x: CGFloat, y: CGFloat = eyeY, growth: CGFloat = 1) -> CGPath {
        line([(x, y), (x, y + 1.6 * growth), (x - 1.1 * growth, y + 3.2 * growth)])
    }

    static func dot(x: CGFloat, y: CGFloat, radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius), transform: nil)
    }

    static let caret: CGPath = {
        let p = CGMutablePath()
        p.addPath(line([(8.5, 1.2), (11.5, 1.2)]))
        p.addPath(line([(10, 1.2), (10, 18.8)]))
        p.addPath(line([(8.5, 18.8), (11.5, 18.8)]))
        return p
    }()

    static let arcs: [CGPath] = [
        quad(from: (14.1, 11.1), control: (15.7, 12.65), to: (13.85, 14.4)),
        quad(from: (16.25, 9.85), control: (18.85, 12.65), to: (15.85, 15.65)),
        quad(from: (18.4, 8.6), control: (22.05, 12.65), to: (17.85, 16.9))
    ]

    static let clock: CGPath = {
        let p = CGMutablePath()
        p.addEllipse(in: CGRect(x: 2.6, y: 2.6, width: 14.8, height: 14.8))
        p.addPath(line([(10, 5.6), (10, 10), (13, 12)]))
        return p
    }()

    static let tickDisc: CGPath = {
        let tick = line([(6.4, 10.2), (8.9, 12.7), (13.7, 7.7)])
            .copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return dot(x: 10, y: 10, radius: 8).subtracting(tick)
    }()

    static let clipFrame: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 6, y: 4))
        p.addLine(to: CGPoint(x: 5, y: 4))
        p.addQuadCurve(to: CGPoint(x: 3, y: 6), control: CGPoint(x: 3, y: 4))
        p.addLine(to: CGPoint(x: 3, y: 16))
        p.addQuadCurve(to: CGPoint(x: 5, y: 18), control: CGPoint(x: 3, y: 18))
        p.addLine(to: CGPoint(x: 15, y: 18))
        p.addQuadCurve(to: CGPoint(x: 17, y: 16), control: CGPoint(x: 17, y: 18))
        p.addLine(to: CGPoint(x: 17, y: 6))
        p.addQuadCurve(to: CGPoint(x: 15, y: 4), control: CGPoint(x: 17, y: 4))
        return p
    }()

    static let clipInside: CGPath = {
        let p = CGMutablePath()
        p.addPath(CGPath(roundedRect: CGRect(x: 7, y: 2, width: 6, height: 4), cornerWidth: 1.8, cornerHeight: 1.8, transform: nil))
        p.addPath(line([(7, 10), (13, 10)]))
        p.addPath(line([(7, 14), (11, 14)]))
        return p
    }()

    static let triangle: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 8.8, y: 3.5))
        p.addQuadCurve(to: CGPoint(x: 11.2, y: 3.5), control: CGPoint(x: 10, y: 1.4))
        p.addLine(to: CGPoint(x: 18, y: 15.5))
        p.addQuadCurve(to: CGPoint(x: 16.7, y: 17.5), control: CGPoint(x: 19, y: 17.5))
        p.addLine(to: CGPoint(x: 3.3, y: 17.5))
        p.addQuadCurve(to: CGPoint(x: 2, y: 15.5), control: CGPoint(x: 1, y: 17.5))
        p.closeSubpath()
        return p
    }()

    static let exclamationStem = line([(10, 7.6), (10, 11.4)])
    static let exclamationDot = line([(10, 14.4), (10, 14.45)])

    private static func line(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        return p
    }

    private static func quad(from: (CGFloat, CGFloat), control: (CGFloat, CGFloat), to: (CGFloat, CGFloat)) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: from.0, y: from.1))
        p.addQuadCurve(to: CGPoint(x: to.0, y: to.1), control: CGPoint(x: control.0, y: control.1))
        return p
    }
}
