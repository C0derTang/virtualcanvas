import XCTest
import AppKit
import QuartzCore
@testable import PenCore
@testable import VirtualCanvas

final class DrawingToolTests: XCTestCase {
    @MainActor private func draw(_ paper: Paper, _ points: Point...) {
        for point in points { paper.plot(point, from: .mouse) }
        paper.lift(.mouse)
    }

    @MainActor private func box(_ paper: Paper, _ start: Double, _ end: Double) {
        draw(paper, Point(start,start), Point(end,start))
        draw(paper, Point(end,start), Point(end,end))
        draw(paper, Point(end,end), Point(start,end))
        draw(paper, Point(start,end), Point(start,start))
    }

    private func pixel(_ data: Data?, _ x: Int, _ y: Int) throws -> NSColor {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(data)))
        return try XCTUnwrap(bitmap.colorAt(x: 2*x, y: 2*y)?.usingColorSpace(.sRGB))
    }

    @MainActor func testBrushMatchingFillHasLiveGuideButExportsSelectedColor() throws {
        let p = Paper()
        p.grid = false
        p.tool = .fill
        draw(p, Point(300,300))
        p.tool = .brush
        p.hover(Point(200,200))
        XCTAssertTrue(p.matchesFill)
        p.plot(Point(200,200), from: .camera)
        p.plot(Point(300,200), from: .camera)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1000, height: 625, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: 0, y: 625)
        ctx.scaleBy(x: 1, y: -1)
        p.paint(ctx, preview: true)
        let live = NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
        XCTAssertTrue((220...280).contains { x in
            (190...210).contains { y in (live.colorAt(x: x, y: y)?.redComponent ?? 0) > 0.55 }
        })
        XCTAssertEqual(p.color, 0)
        XCTAssertLessThan(try pixel(p.png(),250,200).redComponent, 0.25)
        p.lift(.camera)
        p.select(.color(1))
        XCTAssertFalse(p.matchesFill)
        p.select(.color(0))
        p.clear()
        XCTAssertFalse(p.matchesFill)
    }

    @MainActor func testBrushAngleWidthAndHistory() throws {
        let paper = Paper()
        paper.select(.tool(.brush))
        paper.select(.color(1))
        XCTAssertEqual(paper.tool, .brush)
        paper.brushWidth = 32
        draw(paper, Point(100,300), Point(300,100))
        draw(paper, Point(400,100), Point(600,300))
        let painting = paper.png()
        XCTAssertGreaterThan(try pixel(painting, 208, 208).redComponent, 0.95)
        XCTAssertLessThan(try pixel(painting, 508, 192).redComponent, 0.4)
        XCTAssertGreaterThan(try pixel(painting, 508, 192).blueComponent, 0.8)
        paper.undo()
        XCTAssertGreaterThan(try pixel(paper.png(), 500, 200).redComponent, 0.95)
        paper.redo()
        XCTAssertEqual(paper.png(), painting)
        paper.select(.tool(.pen))
        XCTAssertEqual(paper.strokeWidth, 3)
    }

    @MainActor func testFillKeepsHolesAndOutlinesAndOnlyRunsOncePerContact() throws {
        let paper = Paper()
        box(paper, 100, 500)
        box(paper, 200, 300)
        let empty = paper.png()
        paper.select(.tool(.fill))
        paper.select(.color(1))
        draw(paper, Point(150,150), Point(230,230), Point(700,200))
        let blue = paper.png()
        XCTAssertLessThan(try pixel(blue, 150, 150).redComponent, 0.4)
        XCTAssertGreaterThan(try pixel(blue, 150, 150).blueComponent, 0.8)
        XCTAssertLessThan(try pixel(blue, 100, 150).blueComponent, 0.3)
        XCTAssertGreaterThan(try pixel(blue, 230, 230).redComponent, 0.95)
        XCTAssertGreaterThan(try pixel(blue, 700, 200).redComponent, 0.95)
        paper.select(.color(3))
        draw(paper, Point(150,150))
        XCTAssertLessThan(try pixel(paper.png(), 150, 150).blueComponent, 0.4)
        paper.undo()
        XCTAssertEqual(paper.png(), blue)
        paper.select(.color(1))
        draw(paper, Point(160,160))
        XCTAssertTrue(paper.canRedo, "Filling with the same color must preserve history")
        paper.undo()
        XCTAssertEqual(paper.png(), empty)
        paper.redo()
        XCTAssertEqual(paper.png(), blue)
    }

    @MainActor func testFillCrossesViewEdgeOnlyInsideAClosedShape() throws {
        let paper = Paper()
        paper.tool = .brush
        box(paper, 100, 500)
        paper.navigate(to: Viewport(scale: 4, offset: Point(-600,-600)))
        paper.tool = .fill
        paper.color = 2
        draw(paper, Point(250,250))
        paper.navigate(to: Viewport())
        let painted = paper.png()
        XCTAssertLessThan(try pixel(painted, 450, 450).redComponent, 0.2)
        XCTAssertGreaterThan(try pixel(painted, 510, 510).redComponent, 0.95)
        paper.undo()
        paper.tool = .eraser
        draw(paper, Point(250,70), Point(250,130))
        paper.tool = .fill
        draw(paper, Point(250,250))
        XCTAssertLessThan(try pixel(paper.png(), 250, 50).redComponent, 0.2)
        paper.clear()
        paper.navigate(to: Viewport(scale: 2, offset: Point(-200,-100)))
        draw(paper, Viewport.center)
        let background = paper.png()
        XCTAssertGreaterThan(try pixel(background, 50, 150).redComponent, 0.95)
        XCTAssertLessThan(try pixel(background, 150, 150).redComponent, 0.2)
        paper.undo()
        XCTAssertFalse(paper.hasInk)
    }

    @MainActor func testStripSelectsOnFirstTapAndConsumesContactUntilLift() throws {
        let session = Session()
        session.stage = .live
        session.paper.zoom(by: 3)
        let now = CACurrentMediaTime()
        var time = 0.0
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        func tip(_ index: Int, x: Double = 0.75) -> Point {
            let y = (Double(index) + 0.5) / Double(PaletteItem.rows.count)
            return map.cameraPoint(Point(ToolStrip.fraction * x, y))!
        }
        func frame(_ point: Point, down: Bool, initial: [Point] = []) {
            time += 1.0/30
            let reading = Reading(position: point, continuous: true, contact: down ? 1 : 0, gap: nil)
            let live = LiveReading(reading: reading, initialPoints: initial, shade: 0)
            session.receive(CameraFrame(time: time, received: now + time, reading: reading,
                                        elapsed: 0, hostTime: nil, snapshot: nil, live: live))
        }
        let canvas = Point(0.5,0.5)
        for _ in 0..<30 { frame(tip(1), down: false) }
        XCTAssertEqual(session.palette, .tool(.brush))
        XCTAssertEqual(session.paper.tool, .pen, "Hover only highlights")
        frame(tip(1), down: true)
        XCTAssertEqual(session.paper.tool, .brush)
        frame(tip(2), down: true)
        frame(canvas, down: true)
        XCTAssertEqual(session.paper.tool, .brush, "Sliding cannot select a second tool")
        XCTAssertFalse(session.paper.hasInk)
        frame(tip(2), down: false)
        frame(canvas, down: true, initial: [tip(2)])
        XCTAssertEqual(session.paper.tool, .fill, "Use the restored first contact")
        let swatches = [["White", "Black"], ["Red", "Blue"], ["Orange", "Indigo"],
                        ["Yellow", "Violet"], ["Green", "Teal"]]
        for (row, pair) in swatches.enumerated() {
            for (column, name) in pair.enumerated() {
                let target = tip(row + 5, x: column == 0 ? 0.25 : 0.75)
                frame(target, down: false)
                frame(target, down: true)
                XCTAssertEqual(session.paper.title(for: .color(session.paper.color)), name)
                XCTAssertEqual(session.paper.tool, .fill)
            }
        }
        XCTAssertEqual(session.paper.tool, .fill)
        XCTAssertFalse(session.paper.canUndo)
        frame(tip(0), down: false)
        frame(tip(0), down: true)
        frame(canvas, down: false)
        frame(canvas, down: true)
        frame(tip(3), down: true)
        XCTAssertEqual(session.paper.tool, .pen, "Dragging ink into the strip cannot select a tool")
        XCTAssertTrue(session.paper.hasInk)
        session.paper.undo()
        XCTAssertFalse(session.paper.hasInk)
        frame(tip(3), down: false)
        session.setActive(false)
        XCTAssertNil(session.palette)
    }

    @MainActor func testFastSweepAlongStripDoesNotMarkCanvasButEdgeTapStillWorks() {
        let session = Session()
        session.stage = .live
        let now = CACurrentMediaTime()
        // Camera pixels from 44ECE. The divider is at x = 300.2.
        func frame(_ t: Double, _ x: Double, _ y: Double, down: Bool, first: Point? = nil) {
            let size = Point(1920,1440)
            let reading = Reading(position: Point(x,y)/size, continuous: true, contact: down ? 1 : 0, gap: nil)
            let live = LiveReading(reading: reading, initialPoints: first.map { [$0/size] } ?? [], shade: 0.48)
            session.receive(CameraFrame(time: t, received: now+t, reading: reading, elapsed: 0,
                                        hostTime: nil, snapshot: nil, live: live))
        }
        frame(0, 295, 637, down: false)
        frame(0.033, 304, 653, down: false)
        frame(0.067, 307, 682, down: false)
        frame(0.10, 310, 716, down: false)
        frame(0.133, 310, 742, down: true, first: Point(310,716))
        frame(0.166, 311, 758, down: true)
        frame(0.20, 309, 801, down: true)
        frame(0.233, 305, 843, down: false)
        XCTAssertFalse(session.paper.canUndo)
        XCTAssertEqual(session.paper.tool, .pen)
        frame(0.266, 304, 842, down: true)
        XCTAssertTrue(session.paper.hasInk)
        session.paper.undo()
        XCTAssertFalse(session.paper.hasInk)
    }

    func testStripSweepWithoutRestoredEntryPoint() {
        var strip = ToolStrip()
        _ = strip.grazesEdge(Point(0.085,0.4), time: 0, down: false, first: nil)
        _ = strip.grazesEdge(Point(0.095,0.48), time: 0.03, down: false, first: nil)
        XCTAssertTrue(strip.grazesEdge(Point(0.095,0.51), time: 0.06, down: true, first: nil))
        XCTAssertFalse(strip.grazesEdge(Point(0.12,0.52), time: 0.09, down: true, first: nil))
    }

    @MainActor func testFillBridgesSmallCameraLoopGapsOnlyWhenTappedInside() throws {
        for (source, gap, shouldHold) in [(Paper.Source.camera, 16.0, true), (.camera, 60, false), (.mouse, 16, false)] {
            let p = Paper()
            for pt in [Point(200,200),Point(200,270),Point(270,270),Point(270,200),Point(200+gap,200)] {
                p.plot(pt, from: source)
            }
            p.lift(source)
            let ink = p.png()
            p.tool = .fill
            p.color = 1
            draw(p, Point(235,235))
            let filled = p.png()
            XCTAssertLessThan(try pixel(filled,235,235).redComponent, 0.4)
            XCTAssertEqual(try pixel(filled,100,100).redComponent > 0.95, shouldHold)
            p.undo()
            XCTAssertEqual(p.png(),ink)
            draw(p, Point(100,100))
            XCTAssertLessThan(try pixel(p.png(),235,235).redComponent, 0.4)
        }
    }

    func testRecordedToolAndColorTapsStillHitTheirTargets() throws {
        // First pressed frames from 44ECE at 1920 × 1440.
        let taps: [(Point, PaletteItem)] = [
            (Point(202,294), .tool(.pen)), (Point(229,788), .color(1)),
            (Point(236,477), .tool(.fill)), (Point(241,689), .color(0)),
            (Point(290,399), .tool(.brush))
        ]
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        for (pixel, expected) in taps {
            let point = try XCTUnwrap(map.project(pixel / Point(1920,1440)))
            XCTAssertEqual(ToolStrip.item(at: point), expected)
        }
    }

    func testStripMatchesCameraPreviewAndCanvasEdges() throws {
        let map = try XCTUnwrap(DeskMap([Point(0.1,0.2), Point(0.8,0.1), Point(0.95,0.9), Point(0.05,0.8)]))
        for y in [0.0, 0.5, 1.0] {
            let boundary = Point(ToolStrip.fraction, y)
            let camera = try XCTUnwrap(map.cameraPoint(boundary))
            XCTAssertLessThan((try XCTUnwrap(map.project(camera)) - boundary).length, 1e-8)
            XCTAssertEqual(ToolStrip.canvas(boundary), Point(0,y))
            XCTAssertEqual(ToolStrip.canvas(Point(1,y)), Point(1,y))
        }
        XCTAssertEqual(ToolStrip.item(at: Point(0,0)), .tool(.pen))
        XCTAssertEqual(ToolStrip.item(at: Point(0,1)), .picker)
        XCTAssertEqual(ToolStrip.item(at: Point(ToolStrip.fraction * 0.99,1)), .clear)
        XCTAssertNil(ToolStrip.canvas(Point(0,0.5)))
    }

    @MainActor func testRefinedPointReplacesLiveTipInExportAndUndoHistory() throws {
        let paper = Paper()
        paper.width = 4
        paper.plot(Point(100,200), from: .camera)
        paper.plot(Point(150,210), from: .camera)
        XCTAssertLessThan(try pixel(paper.png(), 150, 210).redComponent, 0.4)
        paper.plot(Point(200,200), from: .camera, refined: Point(150,200))
        let beforeLift = paper.png()
        paper.lift(.camera)
        XCTAssertEqual(paper.png(), beforeLift)
        XCTAssertLessThan(try pixel(beforeLift, 150, 200).redComponent, 0.4)
        XCTAssertGreaterThan(try pixel(beforeLift, 150, 208).redComponent, 0.95)
        paper.undo()
        XCTAssertFalse(paper.hasInk)
        paper.redo()
        XCTAssertEqual(paper.png(), beforeLift)
    }
}
