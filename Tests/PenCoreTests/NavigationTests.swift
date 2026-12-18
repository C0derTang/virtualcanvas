import XCTest
import AppKit
import QuartzCore
@testable import PenCore
@testable import VirtualCanvas

final class NavigationTests: XCTestCase {
    private let map = DeskMap(DeskMap.standard)!

    func testViewportRoundTripAndZoomBounds() {
        let anchor = Point(170,290)
        let view = Viewport().panned(by: Point(-3400,8000))
        let world = view.world(anchor)
        let enlarged = view.zoomed(by: 1000, at: anchor)
        XCTAssertEqual(enlarged.screen(world), anchor)
        XCTAssertEqual(enlarged.scale, 32)
        let reduced = enlarged.zoomed(by: 0.00001, at: anchor)
        XCTAssertEqual(reduced.screen(world), anchor)
        XCTAssertEqual(reduced.scale, 1/32.0)
        XCTAssertEqual(reduced.zoomed(by: .nan, at: anchor), reduced)
    }

    func testPointPinchAndFoldedHand() throws {
        let size = Point(1200,800)
        var joints: [HandPose.Joint:Point] = [
            .indexMCP: Point(550,500), .indexPIP: Point(550,400), .indexTip: Point(550,300),
            .middleTip: Point(630,450), .littleMCP: Point(690,540),
            .thumbTip: Point(590,470), .thumbMP: Point(525,560)
        ]
        let pan = try XCTUnwrap(HandPose.recognize(joints, size: size))
        XCTAssertNil(pan.thumb)
        joints[.thumbTip] = Point(390,410)
        let spread = try XCTUnwrap(HandPose.recognize(joints, size: size))
        XCTAssertEqual(spread.thumb, Point(390,410)/size)
        joints[.thumbTip] = Point(530,320)
        XCTAssertNotNil(HandPose.recognize(joints, size: size)?.thumb)
        joints[.middleTip] = Point(625,300)
        XCTAssertNil(HandPose.recognize(joints, size: size), "An open hand releases navigation")
        joints[.middleTip] = Point(630,450)
        joints[.indexTip] = Point(575,465)
        XCTAssertNil(HandPose.recognize(joints, size: size), "A bent index is not a pointer")
    }

    func testGestureChangesAndMissingFramesReanchor() throws {
        var nav = HandNavigation()
        var view = Viewport()
        func step(_ time: Double, _ x: Double, thumb: Double? = nil) {
            let pose = HandPose(index: Point(x,0.5), thumb: thumb.map { Point($0,0.5) })
            view = nav.update([pose], at: time, map: map, view: view)
        }
        step(1,0.4)
        XCTAssertNil(nav.mode)
        step(1.03,0.401)
        XCTAssertEqual(nav.mode, .pan)
        XCTAssertEqual(view, Viewport(), "Small tracking jitter must not drift")
        step(1.06,0.46)
        XCTAssertGreaterThan(view.offset.x, 50)
        let panned = view
        step(1.09,0.46,thumb:0.32)
        XCTAssertEqual(view, panned)
        let anchor = try XCTUnwrap(map.project(Point(0.39,0.5))) * Motion.paper
        let world = view.world(anchor)
        step(1.12,0.5,thumb:0.25)
        XCTAssertEqual(nav.mode, .zoom)
        XCTAssertGreaterThan(view.scale, 1)
        XCTAssertEqual((view.screen(world) - anchor).length, 0, accuracy: 0.0001)
        step(1.15,0.45,thumb:0.39)
        XCTAssertLessThan(view.scale, 1)
        let zoomed = view
        step(1.18,0.41)
        step(1.21,0.8)
        step(1.6,0.76)
        XCTAssertEqual(view, zoomed)
        _ = nav.update([], at: 1.63, map: map, view: view)
        step(1.66,0.72)
        XCTAssertNil(nav.mode)
        XCTAssertEqual(view, zoomed)
    }

    @MainActor func testSessionKeepsInkAndHandsSeparate() {
        let session = Session()
        session.stage = .live
        let now = CACurrentMediaTime()
        func point(_ x: Double, _ time: Double) {
            session.receiveHands([HandPose(index: Point(x,0.5))], received: now + time)
        }
        func draw(_ time: Double) {
            let reading = Reading(position: Point(0.5,0.5), continuous: true, contact: 1, gap: nil)
            session.receive(CameraFrame(time: time, received: now + time, reading: reading,
                                        elapsed: 0, hostTime: nil, snapshot: nil))
        }
        point(0.4,0)
        point(0.45,0.03)
        XCTAssertEqual(session.gesture, .pan)
        draw(0.05)
        XCTAssertFalse(session.paper.hasInk)
        session.receiveHands([], received: now+0.15)
        XCTAssertNil(session.gesture)
        draw(0.17)
        XCTAssertTrue(session.paper.hasInk)
        let location = session.paper.viewport
        point(0.3,0.18)
        point(0.37,0.21)
        XCTAssertEqual(location, session.paper.viewport)
        session.setActive(false)
        point(0.4,0.35)
        point(0.46,0.38)
        XCTAssertNil(session.gesture)
        session.setActive(true)
        session.gesturesEnabled = false
        point(0.4,0.5)
        point(0.46,0.53)
        XCTAssertEqual(location, session.paper.viewport)
    }

    @MainActor func testInkOutsideOriginalPageFitsExportsAndUndoes() throws {
        let paper = Paper()
        paper.width = 12
        let center = Viewport.center
        paper.plot(center, from: .camera)
        let first = try XCTUnwrap(paper.png())
        paper.navigate(to: Viewport().panned(by: Point(1800,0)))
        paper.zoom(by: 2)
        paper.plot(center, from: .camera)
        paper.lift(.camera)
        paper.fit()
        let second = Point(-1300,center.y)
        for p in [center,second] {
            XCTAssertTrue((paper.viewport.screen(p) / Motion.paper).onPage)
        }
        let both = try XCTUnwrap(paper.png())
        let image = try XCTUnwrap(NSBitmapImageRep(data: both))
        for p in [center,second] {
            let x = Int(paper.viewport.screen(p).x * 2)
            let color = try XCTUnwrap(image.colorAt(x: x, y: 625)?.usingColorSpace(.deviceRGB))
            XCTAssertLessThan(color.redComponent, 0.4)
        }
        let background = try XCTUnwrap(image.colorAt(x: 1000, y: 625)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(background.redComponent, 0.95, "Navigation must break the stroke")
        paper.navigate(to: Viewport())
        XCTAssertEqual(paper.png(), both, "An offscreen stroke must survive export")
        paper.undo()
        XCTAssertEqual(paper.png(), first)
        paper.redo()
        XCTAssertEqual(paper.png(), both)
    }
}
