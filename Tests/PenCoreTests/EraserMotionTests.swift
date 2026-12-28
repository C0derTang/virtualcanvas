import XCTest
import AppKit
@testable import PenCore
@testable import VirtualCanvas

final class EraserMotionTests: XCTestCase {
    func testRightEdgeOfAutomaticDeskAndStripDivider() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        let desk = Point(1920,1440)
        let divider = try XCTUnwrap(map.cameraPoint(Point(ToolStrip.fraction,0.5)))
        XCTAssertEqual(divider.x * desk.x, 300.2, accuracy: 0.2)
        XCTAssertNotNil(map.project(Point(1835,428) / desk))
        XCTAssertNil(map.project(Point(1890,428) / desk))
    }

    @MainActor func testRevisingTouchdownRemovesTheApproachFromExport() throws {
        let paper = Paper()
        paper.plot(Point(400,235), from: .camera)
        paper.plot(Point(400,200), from: .camera, refined: Point(400,200))
        paper.plot(Point(440,200), from: .camera)
        paper.lift(.camera)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(paper.png())))
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 800, y: 442)).redComponent, 0.95)
        XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: 820, y: 400)).redComponent, 0.4)
        paper.undo()
        XCTAssertFalse(paper.hasInk)
    }

    func testRimNoiseOnMovingPencilAndTiltAtRest() {
        var motion = Motion()
        for i in 0...12 {
            let x = Double(i)*10 + 100
            let tip = Point(x, i == 7 ? 210 : 200)
            motion.push(tip / Motion.paper, time: Double(i)/30, continuous: true, lead: 0,
                        band: Point(x+18,280) / Motion.paper, shade: 0.59)
            XCTAssertLessThan(abs(motion.ink!.y - 200), 3.0)
            XCTAssertLessThan(abs(motion.ink!.x - x), 3.0)
        }
        for i in 13...20 {
            motion.push(Point(220,200) / Motion.paper, time: Double(i)/30, continuous: true, lead: 0,
                        band: Point(238, i % 2 == 0 ? 272 : 280) / Motion.paper, shade: 0.59)
            XCTAssertLessThan((motion.ink! - Point(220,200)).length, 2)
        }
    }

    func testSmallFastLoopKeepsItsTurningPoint() throws {
        var motion = Motion()
        for (i, point) in [Point(210,200), Point(220,210), Point(214,211)].enumerated() {
            motion.push(point / Motion.paper, time: Double(i)/30, continuous: i != 0,
                        lead: 0, band: (point + Point(10,70)) / Motion.paper)
        }
        let turn = try XCTUnwrap(motion.refined)
        XCTAssertLessThan((turn - Point(220,210)).length, 1.5)
    }

    func testOnlyApproachWithDeepeningShadowCanReviseFirstPoint() {
        for strong in [false,true] {
            var m = Motion()
            m.push(Point(600,300)/Motion.paper, time: 0, continuous: false, lead: 0,
                   band: Point(610,380)/Motion.paper, shade: strong ? 0.60 : 0.35)
            XCTAssertEqual(m.ink, Point(600,300))
            m.push(Point(601,278)/Motion.paper, time: 0.033, continuous: true, lead: 0,
                   band: Point(611,360)/Motion.paper, shade: 0.59)
            if strong { XCTAssertNil(m.refined) }
            else { XCTAssertEqual(m.refined, Point(601,278)) }
        }
    }

    @MainActor func testCroppedWritingHandDoesNotTakeOverWiderDesk() {
        let session = Session()
        session.stage = .live
        let now = CACurrentMediaTime()
        for (i, x) in [0.936,0.945,0.953].enumerated() {
            session.receiveHands([HandPose(index: Point(x,0.58), outline: true)], received: now + Double(i)/30)
        }
        XCTAssertNil(session.gesture)
    }

    func testMissingBandOrZeroSmoothingCannotMoveNewStroke() {
        for strength in [0.0, 0.7] {
            var motion = Motion()
            let p = Point(400,300)
            motion.push(p/Motion.paper, time: 0, continuous: false, lead: 0,
                        smoothing: strength, band: Point(420,385)/Motion.paper, shade: 0.32)
            let next = Point(401,280)
            motion.push(next/Motion.paper, time: 0.033, continuous: strength == 0, lead: 0,
                        smoothing: strength, band: Point(420,365)/Motion.paper, shade: 0.62)
            XCTAssertNil(motion.refined)
            XCTAssertEqual(motion.ink, next)
            motion.push(Point(0.7,0.5), time: 0.067, continuous: false, lead: 0)
            XCTAssertEqual(motion.ink, Point(700,312.5))
            XCTAssertNil(motion.refined)
        }
    }
}
