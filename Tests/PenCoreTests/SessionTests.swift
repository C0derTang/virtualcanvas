import XCTest
import AppKit
import QuartzCore
import PenCore
@testable import VirtualCanvas

final class SessionTests: XCTestCase {
    @MainActor func testDragAndCancel() {
        let session = Session()
        session.stage = .desk
        session.corners = DeskMap.standard
        session.moveCorner(0, to: Point(0.1,0.12))
        XCTAssertEqual(session.corners[0], Point(0.1,0.12))
        session.moveCorner(0, to: Point(0.97,0.98))
        XCTAssertEqual(session.corners[0], Point(0.1,0.12))
        session.useCorners()
        session.startPair(now: 1)
        XCTAssertTrue(session.capturing)
        session.restartPen()
        XCTAssertNil(session.countdown)
        session.backToDesk()
        XCTAssertEqual(session.corners[0], Point(0.1,0.12))
    }

    @MainActor func testCalibrateDrawLiftAndExport() throws {
        let session = Session()
        session.stage = .desk
        for p in [Point(0,0), Point(1,0), Point(1,1), Point(0,1)] { session.select(p) }
        session.useCorners()

        @MainActor func capture(_ fixture: Fixture, after time: Double) throws {
            let image = try XCTUnwrap(CGImage(width: 320, height: 240, bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: Fixture.stride, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                provider: try XCTUnwrap(CGDataProvider(data: fixture.bytes as CFData)), decode: nil,
                shouldInterpolate: true, intent: .defaultIntent))
            let snapshot = Snapshot(image: image, data: fixture.bytes, stride: Fixture.stride)
            session.receive(CameraFrame(time: time, received: time, reading: nil,
                                        elapsed: 0, hostTime: nil, snapshot: nil))
            session.receive(CameraFrame(time: time+0.03, received: time+0.03, reading: nil,
                                        elapsed: 0, hostTime: nil, snapshot: snapshot))
        }
        XCTAssertEqual(session.stage, .touch)
        session.startPair(now: 0)
        try capture(Fixture(90), after: 3)
        XCTAssertEqual(session.stage, .lift)
        XCTAssertNil(session.snapshot, "The countdown must keep showing live video between poses")
        try capture(Fixture(90), after: 6.1)
        session.select(Fixture(90).point)
        XCTAssertNil(session.error)
        XCTAssertEqual(session.stage, .lift)
        session.select(Fixture(90).point)
        XCTAssertTrue(session.suggestNewLift)
        XCTAssertNil(session.error)
        XCTAssertNil(session.profile)
        session.retakeLift(now: 7)
        XCTAssertNil(session.snapshot)
        session.cancelCountdown()
        XCTAssertFalse(session.capturing)
        XCTAssertNotNil(session.snapshot)
        XCTAssertEqual(session.anchor, Fixture(90).point)
        session.correctTouch()
        XCTAssertNotNil(session.snapshot)
        session.select(Fixture(90).point)
        session.retakeLift(now: 10)
        try capture(Fixture(105,strength: 0), after: 13)
        XCTAssertEqual(session.stage, .verify, "One tip click should locate the offset lifted pen")
        XCTAssertNil(session.snapshot)

        let profile = try XCTUnwrap(session.profile)
        let tracker = Tracker()
        var time = 0.0
        @MainActor func frame(_ x: Int?, _ strength: Int = 55, age: Double = 0, gap: Int = 0) {
            time += 1.0/30
            let result = Fixture(x, strength: strength, gap: gap).frame {
                tracker.track($0, profile: profile, time: time)
            }
            session.receive(CameraFrame(time: time, received: CACurrentMediaTime()-age, reading: result,
                                        elapsed: 0, hostTime: nil, snapshot: nil))
        }
        let paper = session.paper
        paper.width = 10
        frame(90)
        XCTAssertTrue(session.pressed)
        XCTAssertFalse(paper.hasInk, "Checking contact must never mark the page")
        session.startDrawing()
        frame(90,0)
        XCTAssertTrue(session.tracking)
        XCTAssertFalse(session.pressed)
        XCTAssertFalse(paper.hasInk)
        frame(90)
        XCTAssertTrue(session.pressed)
        frame(100)
        frame(110)
        session.threshold = 0.38
        frame(120,72,gap: 2)
        XCTAssertFalse(session.pressed)
        frame(140,72,gap: 2)
        XCTAssertFalse(session.pressed)
        frame(150)
        frame(nil)
        XCTAssertFalse(session.tracking)
        XCTAssertFalse(session.pressed)
        frame(190)
        frame(200)
        frame(215,0)
        frame(225, age: 0.2)
        XCTAssertFalse(session.pressed)
        session.setActive(false)
        frame(235)
        XCTAssertFalse(session.pressed)
        let png = try XCTUnwrap(paper.png())
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(bitmap.pixelsWide, 2000)
        XCTAssertEqual(bitmap.pixelsHigh, 1250)
        func red(_ deskX: Int) throws -> CGFloat {
            // Fixture positions span the whole desk. The PNG only includes the drawing area.
            let x = (Double(deskX) - 2000 * ToolStrip.fraction) / (1 - ToolStrip.fraction)
            return try XCTUnwrap(bitmap.colorAt(x: Int(x.rounded()), y: 471)?.usingColorSpace(.deviceRGB)).redComponent
        }
        XCTAssertLessThan(try red(620), 0.4)
        XCTAssertGreaterThan(try red(820), 0.95, "Lifting must break the stroke")
        XCTAssertLessThan(try red(940), 0.4, "A single stationary tap must produce a dot")
        XCTAssertGreaterThan(try red(1070), 0.95, "Lost tips must break the stroke")
        XCTAssertLessThan(try red(1220), 0.4)
        XCTAssertGreaterThan(try red(1340), 0.95, "Hover must not leave ink")
        paper.grid = false
        paper.hover(Point(40,40))
        XCTAssertEqual(png, paper.png(), "Grid and cursor must not affect exported ink")
        paper.clear()
        XCTAssertFalse(paper.hasInk)
        paper.undo()
        XCTAssertEqual(png, paper.png())
        paper.redo()
        XCTAssertFalse(paper.hasInk)
        session.stop()
    }
}
