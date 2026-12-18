import SwiftUI
import PenCore

extension Point {
    var cg: CGPoint { CGPoint(x: x, y: y) }
}

private final class Line {
    let color: CGColor
    let size: CGFloat
    let path = CGMutablePath()
    var end: CGPoint
    var bounds: CGRect
    var isDot = true

    init(_ point: CGPoint, color: CGColor, size: CGFloat) {
        self.color = color
        self.size = size
        end = point
        bounds = CGRect(origin: point, size: .zero).insetBy(dx: -size, dy: -size)
        path.move(to: point)
    }

    func extend(_ point: CGPoint) {
        if end != point { isDot = false }
        let midpoint = CGPoint(x: (end.x + point.x)/2, y: (end.y + point.y)/2)
        path.addQuadCurve(to: midpoint, control: end)
        bounds = bounds.union(CGRect(origin: point, size: .zero).insetBy(dx: -size, dy: -size))
        end = point
    }

    func paint(_ ctx: CGContext) {
        if isDot {
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: end.x-size/2, y: end.y-size/2, width: size, height: size))
            return
        }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(size)
        ctx.addPath(path)
        ctx.addLine(to: end)
        ctx.strokePath()
    }
}

@MainActor final class Paper: ObservableObject {
    enum Source { case mouse, camera }
    static let colors = ["22252B", "415CE7", "008472", "EC5737", "A245B3"]
    @Published var color = 0
    @Published var width = 3.0
    @Published var erasing = false
    @Published var grid = true { didSet { refresh() } }
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var hasInk = false
    private var lines = [Line]()
    private var undoStack = [[Line]]()
    private var redoStack = [[Line]]()
    private var active: Source?
    private var cursor: Point?
    weak var view: PaperView?

    private func historyChanged() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        hasInk = !lines.isEmpty
        refresh()
    }
    private func mark() {
        if undoStack.count >= 100 { undoStack.removeFirst() }
        undoStack.append(lines)
        redoStack.removeAll()
    }
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        active = nil
        redoStack.append(lines)
        lines = previous
        historyChanged()
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        active = nil
        undoStack.append(lines)
        lines = next
        historyChanged()
    }
    func clear() {
        guard hasInk else { return }
        active = nil
        mark()
        lines = []
        historyChanged()
    }
    func refresh() { view?.needsDisplay = true }
    private func refresh(near point: CGPoint, through other: CGPoint? = nil) {
        guard let view else { return }
        let sx = view.bounds.width / 1000, sy = view.bounds.height / 625
        let region = CGRect(origin: point, size: .zero)
            .union(CGRect(origin: other ?? point, size: .zero))
            .insetBy(dx: -32, dy: -32)
        view.setNeedsDisplay(region.applying(CGAffineTransform(scaleX: sx, y: sy)))
    }

    func plot(_ point: Point, from source: Source) {
        guard (point / Motion.paper).onPage else { lift(source); return }
        if active == .mouse && source == .camera { return }
        if active != source {
            mark()
            let ink = erasing ? NSColor.white.cgColor : NSColor(Color(hex: Self.colors[color])).cgColor
            lines.append(Line(point.cg, color: ink, size: erasing ? max(18, width * 3) : width))
            active = source
            historyChanged()
        } else if let line = lines.last {
            // Redraw the changed curve and both ends, including the previous midpoint.
            refresh(near: line.path.currentPoint, through: line.end)
            refresh(near: line.end, through: point.cg)
            line.extend(point.cg)
        }
    }
    func lift(_ source: Source) {
        if active == source { active = nil; refresh() }
    }
    func hover(_ point: Point?) {
        guard cursor != point else { return }
        if let cursor { refresh(near: cursor.cg) }
        cursor = point
        if let point { refresh(near: point.cg) }
    }

    func paint(_ ctx: CGContext, preview: Bool) {
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 625))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let clip = ctx.boundingBoxOfClipPath
        for line in lines where line.bounds.intersects(clip) { line.paint(ctx) }
        guard preview else { return }
        if grid {
            ctx.setFillColor(CGColor(gray: 0.4, alpha: 0.23))
            for j in 0..<25 {
                for i in 0..<40 {
                    let dot = CGRect(x: CGFloat(25*i+12), y: CGFloat(25*j+12), width: 1.5, height: 1.5)
                    if clip.intersects(dot) { ctx.fillEllipse(in: dot) }
                }
            }
        }
        guard let cursor else { return }
        if active == .camera, let line = lines.last {
            ctx.setStrokeColor(line.color)
            ctx.setLineWidth(line.size)
            ctx.move(to: line.end)
            ctx.addLine(to: cursor.cg)
            ctx.strokePath()
        }
        let r = erasing ? max(9, width * 1.5) : max(5, width/2 + 3)
        let bounds = CGRect(x: cursor.x-r, y: cursor.y-r, width: 2*r, height: 2*r)
        ctx.setLineWidth(3)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.strokeEllipse(in: bounds)
        ctx.setLineWidth(1.5)
        ctx.setStrokeColor(NSColor(Color(hex: "ED542D")).cgColor)
        ctx.strokeEllipse(in: bounds)
    }

    func png() -> Data? {
        guard let context = CGContext(data: nil, width: 2000, height: 1250, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: 1250)
        context.scaleBy(x: 2, y: -2)
        paint(context, preview: false)
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Sketch.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let data = png() else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
        } catch { NSAlert(error: error).runModal() }
    }
}

final class PaperView: NSView {
    var paper: Paper!
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.scaleBy(x: bounds.width/1000, y: bounds.height/625)
        paper.paint(ctx, preview: true)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with event: NSEvent) { mouseDragged(with: event) }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        paper.plot(Point(p.x/bounds.width, p.y/bounds.height) * Motion.paper, from: .mouse)
    }
    override func mouseUp(with event: NSEvent) { paper.lift(.mouse) }
}

struct DrawingArea: NSViewRepresentable {
    let paper: Paper
    func makeNSView(context: Context) -> PaperView {
        let view = PaperView()
        view.paper = paper
        paper.view = view
        return view
    }
    func updateNSView(_ view: PaperView, context: Context) {}
}
