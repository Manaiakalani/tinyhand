import AppKit

enum InkShape {
    case free, line, rectangle, square

    init(_ flags: CGEventFlags) {
        let shift = flags.contains(.maskShift)
        if flags.contains(.maskControl) {
            self = shift ? .square : .rectangle
            return
        }
        self = shift ? .line : .free
    }
}

final class Ink {
    let layer = CALayer()
    var keep: Bool { Preferences.fadeSeconds <= 0 }

    static let purple = CGColor(srgbRed: 0.53, green: 0.33, blue: 0.95, alpha: 1)
    static let red = CGColor(srgbRed: 1.0, green: 0.16, blue: 0.12, alpha: 1)

    static func hex(_ v: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    var color = Ink.purple
    var scale: CGFloat = 2
    private var fadeDelay: CFTimeInterval { max(0.5, Preferences.fadeSeconds) }
    private let fadeDuration: CFTimeInterval = 0.6

    var arrow = false {
        didSet {
            if arrow != oldValue {
                redraw()
            }
        }
    }

    var shape = InkShape.free {
        didSet {
            if shape != oldValue {
                redraw()
            }
        }
    }

    private static let snapAngle = CGFloat.pi / 30

    private var stroke: CAShapeLayer?
    private var points: [CGPoint] = []

    var isDrawing: Bool { stroke != nil }

    init() {
        layer.masksToBounds = false
    }

    func begin(at point: CGPoint, width: CGFloat) {
        let s = CAShapeLayer()
        s.strokeColor = color
        s.fillColor = nil
        s.lineWidth = width
        s.lineCap = .round
        s.lineJoin = .round
        s.shadowColor = NSColor.black.cgColor
        s.shadowOpacity = 0.18
        s.shadowRadius = 1.5
        s.shadowOffset = CGSize(width: 1, height: -1.5)
        layer.addSublayer(s)
        stroke = s
        points = [point]
        redraw()
    }

    func extend(to point: CGPoint) {
        guard stroke != nil, let last = points.last else {
            return
        }
        if hypot(point.x - last.x, point.y - last.y) < 1.5 {
            return
        }
        points.append(point)
        redraw()
    }

    func end() {
        guard let s = stroke else {
            return
        }
        stroke = nil
        points = []
        arrow = false
        shape = .free
        freeze(s)
        if keep {
            return
        }
        fade(s, after: fadeDelay, over: fadeDuration)
    }

    func clear() {
        stroke = nil
        points = []
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    private func freeze(_ s: CAShapeLayer) {
        guard let path = s.path else {
            return
        }
        let pad = s.lineWidth / 2 + s.shadowRadius * 3 + max(abs(s.shadowOffset.width), abs(s.shadowOffset.height)) + 2
        let box = path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad).integral
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.bounds = box
        s.position = CGPoint(x: box.midX, y: box.midY)
        s.rasterizationScale = scale
        s.shouldRasterize = true
        CATransaction.commit()
    }

    private func fade(_ s: CAShapeLayer, after delay: CFTimeInterval, over duration: CFTimeInterval) {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1
        anim.toValue = 0
        anim.beginTime = CACurrentMediaTime() + delay
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeIn)
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        s.add(anim, forKey: "fade")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + duration) { [weak s] in
            s?.removeFromSuperlayer()
        }
    }

    private func redraw() {
        guard let s = stroke, let first = points.first else {
            return
        }
        let path = shapePath(from: first, to: points.last ?? first, headSize: max(14, s.lineWidth * 3.2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.path = path
        CATransaction.commit()
    }

    private func shapePath(from first: CGPoint, to last: CGPoint, headSize: CGFloat) -> CGMutablePath {
        switch shape {
        case .free:
            let path = smoothPath(first)
            if arrow {
                addHead(to: path, along: points, size: headSize)
            }
            return path
        case .line:
            let end = Ink.snapped(from: first, to: last)
            let path = CGMutablePath()
            path.move(to: first)
            path.addLine(to: end)
            if arrow {
                addHead(to: path, along: [first, end], size: headSize)
            }
            return path
        case .rectangle:
            return Ink.box(from: first, width: last.x - first.x, height: last.y - first.y)
        case .square:
            let width = last.x - first.x
            let height = last.y - first.y
            let side = max(abs(width), abs(height))
            return Ink.box(from: first, width: width < 0 ? -side : side, height: height < 0 ? -side : side)
        }
    }

    private static func box(from origin: CGPoint, width: CGFloat, height: CGFloat) -> CGMutablePath {
        let path = CGMutablePath()
        path.addRect(CGRect(x: origin.x, y: origin.y, width: width, height: height).standardized)
        return path
    }

    private static func snapped(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let step = CGFloat.pi / 4
        let angle = atan2(dy, dx)
        let nearest = (angle / step).rounded() * step
        guard abs(angle - nearest) <= snapAngle else {
            return end
        }
        let length = dx * cos(nearest) + dy * sin(nearest)
        return CGPoint(x: start.x + cos(nearest) * length, y: start.y + sin(nearest) * length)
    }

    private func smoothPath(_ first: CGPoint) -> CGMutablePath {
        let path = CGMutablePath()
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: first)
        }
        for i in 1..<max(1, points.count) {
            let p = points[i]
            let prev = points[i - 1]
            let mid = CGPoint(x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2)
            path.addQuadCurve(to: mid, control: prev)
        }
        if points.count > 1, let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    // Aims the head along the last stretch of the stroke, so a wobble at the very end doesn't twist it.
    private func addHead(to path: CGMutablePath, along points: [CGPoint], size: CGFloat) {
        guard let end = points.last else {
            return
        }
        let back = points.last { hypot(end.x - $0.x, end.y - $0.y) >= size * 1.2 } ?? points.first ?? end
        let length = hypot(end.x - back.x, end.y - back.y)
        guard length > 1 else {
            return
        }
        let head = min(size, length * 0.8)
        let angle = atan2(end.y - back.y, end.x - back.x)
        let spread = CGFloat.pi / 7
        for side: CGFloat in [-1, 1] {
            let a = angle + .pi + side * spread
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + cos(a) * head, y: end.y + sin(a) * head))
        }
    }
}
