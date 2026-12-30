import CoreGraphics

final class Line {
    static let brushAngle = -CGFloat.pi / 4
    static let brushAspect = 0.32
    let color: CGColor
    let size: CGFloat
    private let path = CGMutablePath()
    private let nib: CGAffineTransform
    private let inverse: CGAffineTransform
    private let fillTolerance: CGFloat
    private var start: CGPoint
    // The last curve stays editable until the next measurement arrives.
    // Both live paint and export include it, even on a two-point stroke.
    private var control: CGPoint?
    private(set) var end: CGPoint
    private(set) var bounds: CGRect
    private var isDot = true
    var midpoint: CGPoint { path.currentPoint.applying(nib) }

    init(_ point: CGPoint, color: CGColor, size: CGFloat, brush: Bool, fillTolerance: CGFloat = 0) {
        self.fillTolerance = fillTolerance
        start = point
        self.color = color
        self.size = size
        // A broad, angled nib gives fine upstrokes and heavy downstrokes.
        // Smooth the centerline in nib space, then restore it for painting.
        nib = brush ? CGAffineTransform(rotationAngle: Self.brushAngle).scaledBy(x: 1, y: Self.brushAspect) : .identity
        inverse = nib.inverted()
        end = point
        bounds = CGRect(origin: point, size: .zero).insetBy(dx: -size, dy: -size)
        path.move(to: point.applying(inverse))
    }

    private func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x)/2, y: (a.y + b.y)/2).applying(inverse)
    }

    func extend(_ point: CGPoint, refined: CGPoint? = nil) {
        let settled = refined ?? end
        if control == nil, settled != end {
            start = settled
            path.move(to: settled.applying(inverse))
            bounds = CGRect(origin: settled, size: .zero).insetBy(dx: -size, dy: -size)
        }
        if settled != point { isDot = false }
        if let control {
            path.addQuadCurve(to: middle(control, settled), control: control.applying(inverse))
        }
        control = settled
        if settled != end {
            bounds = bounds.union(CGRect(origin: settled, size: .zero).insetBy(dx: -size, dy: -size))
        }
        bounds = bounds.union(CGRect(origin: point, size: .zero).insetBy(dx: -size, dy: -size))
        end = point
    }

    private var dot: CGRect {
        CGRect(origin: end.applying(inverse), size: .zero).insetBy(dx: -size/2, dy: -size/2)
    }

    func outline(enclosing tap: CGPoint? = nil) -> CGPath {
        var transform = nib
        // Stroke even a zero-length segment so dots and longer strokes have
        // the same winding when combined for a bucket operation.
        let center = path.mutableCopy()!
        if let control {
            center.addQuadCurve(to: middle(control, end), control: control.applying(inverse))
        }
        center.addLine(to: end.applying(inverse))
        // Only bridge the gap in the bucket mask, and only for a tap
        // inside a nearly closed camera loop. Leave freehand ink alone.
        if let tap, fillTolerance > 0, bounds.contains(tap) {
            let gap = hypot(end.x-start.x, end.y-start.y)
            let span = min(bounds.width, bounds.height) - 2 * size
            if gap > size, gap <= min(fillTolerance, 0.4 * span),
               center.contains(tap.applying(inverse)) {
                center.closeSubpath()
            }
        }
        let stroke = center.copy(strokingWithWidth: size, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return stroke.copy(using: &transform)!
    }

    func paint(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.concatenate(nib)
        if isDot {
            ctx.setFillColor(color)
            ctx.fillEllipse(in: dot)
        } else {
            ctx.setStrokeColor(color)
            ctx.setLineWidth(size)
            ctx.addPath(path)
            if let control {
                ctx.addQuadCurve(to: middle(control, end), control: control.applying(inverse))
            }
            ctx.addLine(to: end.applying(inverse))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    func paintTail(_ ctx: CGContext, to point: CGPoint) {
        ctx.saveGState()
        ctx.concatenate(nib)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(size)
        ctx.move(to: end.applying(inverse))
        ctx.addLine(to: point.applying(inverse))
        ctx.strokePath()
        ctx.restoreGState()
    }
}

enum Mark {
    case stroke(Line)
    case fill(CGPath, CGColor)
    case image(CGImage, CGRect)

    var bounds: CGRect {
        switch self {
        case let .stroke(line): line.bounds
        case let .fill(path, _): path.boundingBoxOfPath
        case let .image(_, rect): rect
        }
    }

    func paint(_ ctx: CGContext) {
        switch self {
        case let .stroke(line): line.paint(ctx)
        case let .image(image, rect):
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
            ctx.restoreGState()
        case let .fill(path, color):
            ctx.setFillColor(color)
            ctx.addPath(path)
            ctx.fillPath()
        }
    }

    /// Reconstruct the visible area of the tapped color in paint order.
    /// Separate connected components after compositing so an eraser can
    /// reopen a boundary and a later stroke can split a previous fill.
    static func bucket(at point: CGPoint, color: CGColor, marks: [Mark], visible: CGRect) -> Mark? {
        if case let .image(_, rect) = marks.first, rect.contains(point) {
            return pixelBucket(at: point, color: color, marks: marks, rect: rect)
        }
        let shapes = marks.map { mark -> (path: CGPath, color: CGColor) in
            switch mark {
            case let .stroke(line): (line.outline(enclosing: point), line.color)
            case let .fill(path, ink): (path, ink)
            // Fills outside an imported drawing stop at its edges.
            case let .image(_, rect): (CGPath(rect: rect, transform: nil), .clear)
            }
        }
        let white = CGColor(gray: 1, alpha: 1)
        let target = shapes.last { $0.path.contains(point) }?.color ?? white
        guard target != color else { return nil }
        let extent = marks.reduce(visible) { $0.union($1.bounds) }.insetBy(dx: -1, dy: -1)
        var area: CGPath = target == white ? CGPath(rect: extent, transform: nil) : CGMutablePath()
        // Batch runs of strokes with the same effect. Repeatedly subtracting
        // each stroke from a growing path is quadratic on a page of writing.
        var index = 0
        while index < shapes.count {
            let adding = shapes[index].color == target
            let group = CGMutablePath()
            if case .stroke = marks[index] {
                while index < shapes.count, case .stroke = marks[index],
                      (shapes[index].color == target) == adding {
                    group.addPath(shapes[index].path)
                    index += 1
                }
            } else {
                group.addPath(shapes[index].path)
                index += 1
            }
            area = adding ? area.union(group) : area.subtracting(group)
        }
        guard var region = area.componentsSeparated().first(where: { $0.contains(point) }) else { return nil }
        // A closed shape may cross the window edge. Only the infinite
        // background is limited to the current view.
        if region.contains(CGPoint(x: extent.minX + 0.5, y: extent.minY + 0.5)) {
            region = region.intersection(CGPath(rect: visible, transform: nil))
        }
        return .fill(region, color)
    }
}
