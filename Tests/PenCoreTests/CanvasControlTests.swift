import XCTest
import SwiftUI
import QuartzCore
@testable import PenCore
@testable import VirtualCanvas

@MainActor private final class TestDesk {
    let session = Session()
    let map = DeskMap(DeskMap.standard)!
    var time = 0.0
    var paper: Paper { session.paper }

    init() { session.stage = .live }

    func frame(_ desk: Point, down: Bool) {
        time += 1.0 / 30
        let reading = Reading(position: map.cameraPoint(desk)!, continuous: true, contact: down ? 1 : 0, gap: nil)
        let live = LiveReading(reading: reading, initialPoints: [], shade: 0)
        session.receive(CameraFrame(time: time, received: CACurrentMediaTime(), reading: reading,
                                    elapsed: 0, hostTime: nil, snapshot: nil, live: live))
    }

    func rail(_ item: PaletteItem) -> Point {
        let index = PaletteItem.rows.firstIndex { $0.contains(item) }!
        let row = PaletteItem.rows[index]
        let x = (Double(row.firstIndex(of: item)!) + 0.5) / Double(row.count)
        return Point(x * ToolStrip.fraction, (Double(index) + 0.5) / Double(PaletteItem.rows.count))
    }

    func tap(_ point: Point) {
        frame(point, down: false)
        frame(point, down: true)
        frame(point, down: false)
    }
}

final class CanvasControlTests: XCTestCase {
    @MainActor func testZoomedAndPannedInkCannotPaintOutsidePaperView() throws {
        let paper = Paper()
        let view = PaperView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.paper = paper
        paper.view = view
        paper.grid = false
        paper.tool = .fill
        paper.plot(Viewport.center, from: .mouse)
        paper.lift(.mouse)
        let original = try XCTUnwrap(paper.png())
        paper.zoom(by: 1.48)
        paper.navigate(to: paper.viewport.panned(by: Point(28, -40)))
        paper.showHand(paper.layout.origin)

        // Give the native view a drawing context that includes a 10 pt
        // margin on all four sides, just as a shared window surface can.
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 420, height: 320, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 10, y: 310)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()

        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
        for (x, y) in [(9,160), (410,160), (210,9), (210,310), (9,10)] {
            XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent, 0, "Outside at \(x), \(y)")
        }
        for (x, y) in [(10,160), (409,160), (210,10), (210,309)] {
            let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y))
            XCTAssertEqual(pixel.alphaComponent, 1)
            XCTAssertLessThan(pixel.redComponent, 0.3)
        }
        XCTAssertEqual(paper.png(), original, "Clipping must not crop the exported ink")
    }

    @MainActor func testPenHistoryFiresOnceAndClearIsUndoable() {
        let desk = TestDesk()
        let p = desk.paper
        desk.tap(Point(0.4, 0.6))
        desk.tap(Point(0.6, 0.3))
        XCTAssertTrue(p.hasInk)
        desk.frame(desk.rail(.undo), down: false)
        XCTAssertFalse(p.canRedo)
        for _ in 0..<8 { desk.frame(desk.rail(.undo), down: true) }
        desk.frame(desk.rail(.clear), down: true)
        desk.frame(Point(0.5,0.5), down: true)
        XCTAssertTrue(p.hasInk)
        XCTAssertTrue(p.canRedo)
        desk.tap(desk.rail(.redo))
        XCTAssertFalse(p.canRedo)
        desk.tap(desk.rail(.clear))
        XCTAssertFalse(p.hasInk)
        desk.tap(desk.rail(.undo))
        XCTAssertTrue(p.hasInk)
        desk.tap(desk.rail(.redo))
        XCTAssertFalse(p.hasInk)
    }

    @MainActor func testPickerUsesRenderedControlsAndConsumesContactUntilLift() throws {
        let desk = TestDesk()
        let p = desk.paper
        p.tool = .fill
        p.zoom(by: 3)
        let view = PaperView(frame: NSRect(x: 0, y: 0, width: 1150, height: 650))
        view.paper = p
        p.view = view
        desk.tap(desk.rail(.picker))
        XCTAssertTrue(p.pickerOpen)
        let host = NSHostingView(rootView: PickerOverlay(paper: p))
        host.frame = view.bounds
        host.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(1)
        while p.pickerFrames[.spectrum] == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        func point(_ part: PickerPart, _ x: Double, _ y: Double) throws -> Point {
            let rect = try XCTUnwrap(p.pickerFrames[part])
            let unit = Point((rect.minX + x * rect.width) / view.bounds.width,
                             (rect.minY + y * rect.height) / view.bounds.height)
            return Point(ToolStrip.fraction + unit.x * (1 - ToolStrip.fraction), unit.y)
        }
        let hue = try point(.hue, 0.25, 0.5)
        desk.frame(hue, down: false)
        XCTAssertEqual(p.color, 0)
        desk.frame(hue, down: true)
        desk.frame(try point(.hue, 0.5, 0.5), down: true)
        XCTAssertEqual(p.selectedColor.hue, 0.5, accuracy: 0.001)
        desk.tap(try point(.spectrum, 0.8, 0.25))
        XCTAssertEqual(p.selectedColor.saturation, 0.8, accuracy: 0.001)
        XCTAssertEqual(p.selectedColor.brightness, 0.75, accuracy: 0.001)
        XCTAssertEqual(p.tool, .fill)
        desk.tap(try point(.preset("FFDC43"), 0.5, 0.5))
        XCTAssertEqual(p.selectedColor.hex, "FFDC43")
        desk.frame(try point(.done, 0.5, 0.5), down: true)
        XCTAssertFalse(p.pickerOpen)
        desk.frame(Point(0.9,0.9), down: true)
        XCTAssertFalse(p.canUndo)
        desk.tap(desk.rail(.picker))
        // Reproduce the new overlay reporting its bounds on reopen.
        p.pickerFrames = [.panel: CGRect(x: 16, y: 16, width: 344, height: 396)]
        desk.tap(Point(0.9,0.9))
        XCTAssertFalse(p.pickerOpen)
        XCTAssertFalse(p.canUndo)
        desk.tap(Point(0.9,0.9))
        XCTAssertTrue(p.hasInk)
        withExtendedLifetime(host) {}
    }

    @MainActor func testWideAndTallWindowsKeepCircularInkAndReachEveryCorner() {
        for size in [CGSize(width: 1400, height: 500), CGSize(width: 600, height: 900)] {
            let layout = CanvasLayout(size)
            XCTAssertEqual(layout.transform.a, layout.transform.d)
            XCTAssertEqual(layout.screen(Point(0.5,0.5)), Viewport.center)
            let frame = layout.rect.applying(layout.transform)
            XCTAssertEqual(frame.width, size.width, accuracy: 0.001)
            XCTAssertEqual(frame.height, size.height, accuracy: 0.001)
            XCTAssertEqual(frame.minX, 0, accuracy: 0.001)
            XCTAssertEqual(frame.minY, 0, accuracy: 0.001)
            let p = Paper()
            let view = PaperView(frame: frame)
            view.paper = p
            p.view = view
            for unit in [Point(0.01,0.01), Point(0.99,0.99)] {
                p.plot(layout.screen(unit), from: .mouse)
                p.lift(.mouse)
                XCTAssertTrue(p.hasInk)
                p.undo()
            }
        }
    }
}
