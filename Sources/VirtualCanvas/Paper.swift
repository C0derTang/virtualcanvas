import SwiftUI
import PenCore

extension Point {
    var cg: CGPoint { CGPoint(x: x, y: y) }
}

@MainActor final class Paper: ObservableObject {
    enum Source { case mouse, camera }
    @Published var tool = DrawingTool.pen { didSet { checkContrast(at: cursor); refresh() } }
    @Published var color = 0 { didSet { checkContrast(at: cursor); refresh() } }
    @Published var width = 3.0 { didSet { refresh() } }
    @Published var brushWidth = 18.0 { didSet { refresh() } }
    @Published var eraserWidth = 18.0 { didSet { refresh() } }

    var strokeWidth: Double {
        get {
            switch tool {
            case .pen: width
            case .brush: brushWidth
            case .eraser: eraserWidth
            case .fill: 0
            }
        }
        set {
            switch tool {
            case .pen: width = newValue
            case .brush: brushWidth = newValue
            case .eraser: eraserWidth = newValue
            case .fill: break
            }
        }
    }

    func select(_ item: PaletteItem) {
        switch item {
        case let .tool(next): tool = next
        case let .color(index):
            color = index
            if tool == .eraser { tool = .pen }
        }
    }

    @Published var grid = true { didSet { refresh() } }
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var hasInk = false
    @Published private(set) var matchesFill = false
    @Published private(set) var viewport = Viewport()
    private var marks = [Mark]()
    private var undoStack = [[Mark]]()
    private var redoStack = [[Mark]]()
    private var active: Source? { didSet { activeLine = nil } }
    private var activeLine: Line?
    var mouseDown: Bool { active == .mouse }
    private var cursor: Point?
    private var hand: Point?
    weak var view: PaperView?

    // Give feedback without changing the selected ink or recoloring exports.
    private func checkContrast(at point: Point?) {
        var match = false
        if let point, tool == .pen || tool == .brush {
            let world = viewport.world(point).cg
            for case let .fill(path, ink) in marks.reversed() where path.contains(world) {
                match = ink == NSColor(Color(hex: PaletteItem.colors[color].hex)).cgColor
                break
            }
        }
        if matchesFill != match { matchesFill = match }
    }

    private func historyChanged() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        hasInk = !marks.isEmpty
        if active == nil { checkContrast(at: cursor) }
        refresh()
    }
    private func mark() {
        if undoStack.count >= 100 { undoStack.removeFirst() }
        undoStack.append(marks)
        redoStack.removeAll()
    }
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        active = nil
        redoStack.append(marks)
        marks = previous
        historyChanged()
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        active = nil
        undoStack.append(marks)
        marks = next
        historyChanged()
    }
    func clear() {
        guard hasInk else { return }
        active = nil
        mark()
        marks = []
        historyChanged()
    }
    private var inkBounds: CGRect {
        marks.reduce(CGRect.null) { $0.union($1.bounds) }
    }

    func navigate(to next: Viewport) {
        guard next != viewport, next.scale.isFinite, next.scale > 0,
              next.offset.x.isFinite, next.offset.y.isFinite else { return }
        active = nil
        cursor = nil
        viewport = next
        checkContrast(at: nil)
        refresh()
    }

    func zoom(by factor: Double, at point: Point = Viewport.center) {
        navigate(to: viewport.zoomed(by: factor, at: point))
    }

    func fit() { navigate(to: .fitting(inkBounds)) }

    func refresh() { view?.needsDisplay = true }
    private func refresh(near point: CGPoint, through other: CGPoint? = nil) {
        guard let view else { return }
        let sx = view.bounds.width / 1000, sy = view.bounds.height / 625
        let region = CGRect(origin: point, size: .zero)
            .union(CGRect(origin: other ?? point, size: .zero))
            .insetBy(dx: -32, dy: -32)
        view.setNeedsDisplay(region.applying(CGAffineTransform(scaleX: sx, y: sy)))
    }

    func plot(_ point: Point, from source: Source, refined: Point? = nil) {
        guard (point / Motion.paper).onPage else { lift(source); return }
        if active == .mouse && source == .camera { return }
        let world = viewport.world(point)
        if active != source {
            active = source
            checkContrast(at: point)
            let ink = tool == .eraser ? CGColor(gray: 1, alpha: 1)
                : NSColor(Color(hex: PaletteItem.colors[color].hex)).cgColor
            let next: Mark
            if tool == .fill {
                let visible = CGRect(origin: viewport.world(.zero).cg,
                                     size: CGSize(width: Motion.paper.x / viewport.scale,
                                                  height: Motion.paper.y / viewport.scale))
                guard let fill = Mark.bucket(at: world.cg, color: ink, marks: marks, visible: visible)
                    else { return }
                next = fill
            } else {
                let tolerance = source == .camera && tool == .pen ? 22 / viewport.scale : 0
                let line = Line(world.cg, color: ink, size: strokeWidth / viewport.scale,
                                brush: tool == .brush, fillTolerance: tolerance)
                activeLine = line
                next = .stroke(line)
            }
            mark()
            marks.append(next)
            historyChanged()
        } else if let line = activeLine {
            // Redraw the changed curve and both ends, including the previous midpoint.
            let mid = line.midpoint
            let end = viewport.screen(Point(line.end.x, line.end.y)).cg
            refresh(near: viewport.screen(Point(mid.x, mid.y)).cg, through: end)
            refresh(near: end, through: point.cg)
            line.extend(world.cg, refined: refined.map { viewport.world($0).cg })
        }
    }
    func lift(_ source: Source) {
        if active == source { active = nil; refresh() }
    }
    func showHand(_ point: Point?) {
        guard hand != point else { return }
        if let hand { refresh(near: hand.cg) }
        hand = point
        if let hand { refresh(near: hand.cg) }
    }

    func hover(_ point: Point?) {
        guard cursor != point else { return }
        if active == nil { checkContrast(at: point) }
        if let cursor { refresh(near: cursor.cg) }
        cursor = point
        if let point { refresh(near: point.cg) }
    }

    func paint(_ ctx: CGContext, preview: Bool) {
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(Viewport.page)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // Keep the original PNG framing for single-page drawings. Include
        // all ink in a larger drawing, even when the user is looking elsewhere.
        let transform: Viewport
        if preview {
            transform = viewport
        } else {
            let bounds = inkBounds
            transform = Viewport.page.contains(bounds) ? Viewport() : .fitting(bounds, maximum: 1)
        }
        ctx.saveGState()
        ctx.translateBy(x: transform.offset.x, y: transform.offset.y)
        ctx.scaleBy(x: transform.scale, y: transform.scale)
        let clip = ctx.boundingBoxOfClipPath
        for mark in marks where mark.bounds.intersects(clip) {
            mark.paint(ctx)
        }
        if preview, active == .camera, let line = activeLine, let cursor {
            line.paintTail(ctx, to: transform.world(cursor).cg)
        }
        if preview, matchesFill, let line = activeLine {
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5 / transform.scale)
            ctx.setLineDash(phase: 0, lengths: [4 / transform.scale, 3 / transform.scale])
            ctx.addPath(line.outline())
            ctx.strokePath()
        }
        ctx.restoreGState()
        guard preview else { return }
        if grid { paintGrid(ctx) }
        if let hand {
            let color = NSColor(Color.iris)
            let ring = CGRect(x: hand.x - 11, y: hand.y - 11, width: 22, height: 22)
            ctx.setFillColor(color.withAlphaComponent(0.15).cgColor)
            ctx.fillEllipse(in: ring)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: ring)
            return
        }
        guard let cursor else { return }
        let r = tool == .eraser ? strokeWidth/2 : max(5, strokeWidth/2 + 3)
        ctx.saveGState()
        ctx.translateBy(x: cursor.x, y: cursor.y)
        if tool == .brush { ctx.rotate(by: Line.brushAngle) }
        let ry = tool == .brush ? brushWidth * Line.brushAspect/2 + 3 : r
        let bounds = CGRect(x: -r, y: -ry, width: 2*r, height: 2*ry)
        ctx.setLineWidth(3)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.strokeEllipse(in: bounds)
        ctx.setLineWidth(1.5)
        ctx.setStrokeColor(NSColor(Color(hex: "ED542D")).cgColor)
        ctx.strokeEllipse(in: bounds)
        ctx.restoreGState()
    }

    private func paintGrid(_ ctx: CGContext) {
        // Subdivide as we zoom in. Only enumerate dots in the dirty rect.
        let step = 25 * viewport.scale / exp2(round(log2(viewport.scale)))
        let origin = viewport.screen(Point(12, 12))
        let clip = ctx.boundingBoxOfClipPath.intersection(Viewport.page).insetBy(dx: -2, dy: -2)
        guard !clip.isEmpty else { return }
        let left = clip.minX + (origin.x - clip.minX).truncatingRemainder(dividingBy: step)
        let top = clip.minY + (origin.y - clip.minY).truncatingRemainder(dividingBy: step)
        ctx.setFillColor(CGColor(gray: 0.4, alpha: 0.23))
        for y in stride(from: top, through: clip.maxY, by: step) {
            for x in stride(from: left, through: clip.maxX, by: step) {
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
            }
        }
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
    override func scrollWheel(with event: NSEvent) {
        let units = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
        let delta = Point(event.scrollingDeltaX, event.scrollingDeltaY) * units
        paper.navigate(to: paper.viewport.panned(by: delta * Motion.paper / Point(bounds.width, bounds.height)))
    }
    override func magnify(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        paper.zoom(by: 1 + event.magnification, at: Point(p.x/bounds.width, p.y/bounds.height) * Motion.paper)
    }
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
