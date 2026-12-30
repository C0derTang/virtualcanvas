import XCTest
import AppKit
@testable import PenCore
@testable import VirtualCanvas

final class OpenPNGTests: XCTestCase {
    @MainActor func testReopenAndEditExport() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Paper()
        original.width = 120
        original.choose(try XCTUnwrap(InkColor(hex: "E9E92F")))
        for point in [Point(400, 150), Point(650, 150)] {
            original.plot(point, from: .mouse)
            original.lift(.mouse)
        }
        let data = try XCTUnwrap(original.png())
        try data.write(to: url)

        let p = Paper()
        try p.openPNG(url)
        XCTAssertTrue(p.hasInk)
        XCTAssertFalse(p.canUndo)
        XCTAssertEqual(p.png(), data)
        func tap(_ x: Double, _ y: Double) {
            p.plot(p.viewport.screen(Point(x,y)), from: .mouse)
            p.lift(.mouse)
        }
        func sample(_ x: Double, _ y: Double) -> String {
            p.sampling = true
            tap(x, y)
            return p.selectedColor.hex
        }
        p.zoom(by: 1.48, at: Point(400,150))
        XCTAssertEqual(sample(400, 150), "E9E92F")
        p.tool = .fill
        tap(400, 150)
        XCTAssertFalse(p.canUndo)
        p.tool = .pen
        p.select(.color(0))
        p.plot(p.viewport.screen(Point(400,70)), from: .mouse)
        p.plot(p.viewport.screen(Point(400,230)), from: .mouse)
        p.lift(.mouse)
        p.tool = .fill
        p.choose(try XCTUnwrap(InkColor(hex: "183BEF")))
        tap(390, 150)
        XCTAssertEqual(sample(390, 150), "183BEF")
        XCTAssertEqual(sample(410, 150), "E9E92F")
        XCTAssertEqual(sample(650, 150), "E9E92F")
        p.tool = .eraser
        tap(390,150)
        XCTAssertEqual(sample(390, 150), "FFFFFF")
        p.undo()
        XCTAssertEqual(sample(390, 150), "183BEF")
        p.undo()
        p.undo()
        XCTAssertEqual(p.png(), data)
        p.clear()
        XCTAssertFalse(p.hasInk)
        p.undo()
        XCTAssertEqual(p.png(), data)
        p.redo()
        XCTAssertFalse(p.hasInk)
    }

    @MainActor func testBadImportPreservesDrawingAndOpeningOverInkIsUndoable() throws {
        let p = Paper()
        p.plot(Viewport.center, from: .mouse)
        p.lift(.mouse)
        let data = try XCTUnwrap(p.png())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("bad PNG".utf8).write(to: url)
        XCTAssertThrowsError(try p.openPNG(url))
        XCTAssertEqual(p.png(), data)
        try XCTUnwrap(Paper().png()).write(to: url)
        try p.openPNG(url)
        XCTAssertNotEqual(p.png(), data)
        p.undo()
        XCTAssertEqual(p.png(), data)
    }
}
