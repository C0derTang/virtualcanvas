import XCTest
import PenCore
@testable import VirtualCanvas

final class FingerOutlineTests: XCTestCase {
    private enum Pose { case point, open, tucked, aligned, pinch, spread, wide, ledge, fist }

    // A pointing index with the base and wrist below the image. Mirror both
    // the pen and the hand to check the thumb is on the outside in either grip.
    private func image(_ pose: Pose, mirrored: Bool = false, shift: Int = 0,
                       palm: Bool = false, tipY: Int = 70, touching: Bool = true,
                       shallowShadow: Bool = false, redFabric: Bool = false) -> FingerOutline {
        let stride = 320 * 4 + 32
        var bytes = [UInt8](repeating: 205, count: stride * 240)
        // A dark red area below the desk must not become a second tip.
        for y in 224..<240 {
            for x in (redFabric ? 70 : 0)..<320 {
                let i = y * stride + (mirrored ? 319-x : x) * 4
                bytes[i] = redFabric && y < 228 ? 62 : 8
                bytes[i+1] = redFabric && y < 228 ? 68 : 10
                bytes[i+2] = redFabric ? 97 : 36
            }
        }
        // Lifting the finger separates its shadow from the fingertip.
        let shadowY = touching ? tipY : tipY - 19
        for y in (shadowY-3)...(shadowY+8) {
            for dx in 11...21 {
                let x = 120 + shift + dx
                let i = y * stride + (mirrored ? 319-x : x) * 4
                let brightness: UInt8 = shallowShadow ? (y < shadowY+5 ? 180 : 145) : 136
                for channel in 0..<3 { bytes[i+channel] = brightness }
            }
        }
        func fill(_ xs: Range<Int>, _ ys: Range<Int>) {
            for y in ys {
                for dx in xs {
                    let x = 120 + shift + dx
                    let i = y * stride + (mirrored ? 319-x : x) * 4
                    bytes[i] = 109
                    bytes[i+1] = 115
                    bytes[i+2] = 172
                }
            }
        }
        if pose == .fist {
            fill(-40..<90, 85..<240)
        } else {
            fill(-5..<6, tipY..<(tipY+6))
            for y in (tipY+6)..<240 {
                let center = (y-tipY)/4
                fill((center-12)..<(center+13), y..<(y+1))
            }
            if palm { fill(32..<100, 120..<240) }
            if pose == .open {
                fill(32..<55, (tipY-20)..<(tipY+50))
                fill(66..<86, (tipY-20)..<(tipY+50))
            }
            if pose == .tucked { fill(-12..<20, 158..<184) }
            if pose == .aligned { fill(-3..<20, 150..<180) }
            if pose == .spread { fill(-37..<14, 128..<158) }
            if pose == .wide { fill(-66 ..< -42, 165..<190) }
            if pose == .wide || pose == .ledge { fill(-71 ..< -40, 172..<180) }
            if pose == .pinch { fill(-10..<48, 100..<158) }
        }
        return bytes.withUnsafeBufferPointer {
            FingerOutline(width: 320, height: 240, stride: stride, pixels: $0.baseAddress!)
        }
    }

    func testRedFabricBelowDeskCannotCancelPanOrReplaceThumb() throws {
        for mirrored in [false, true] {
            let pen = Point(mirrored ? 0.30 : 0.70, 0.45)
            for pose in [Pose.point, .tucked] {
                let frame = image(pose, mirrored: mirrored, tipY: 111, redFabric: true)
                let hand = try XCTUnwrap(frame.pose(near: pen, continuing: false))
                XCTAssertTrue(hand.touching)
                if pose == .point {
                    XCTAssertNil(hand.thumb)
                } else {
                    let thumb = try XCTUnwrap(hand.thumb)
                    XCTAssertEqual(abs(thumb.x - hand.index.x), 12.0/320, accuracy: 0.001)
                }
            }
        }
    }

    func testCroppedThumbCannotStartGestureWhileWriting() {
        for mirrored in [false, true] {
            let pen = Point(mirrored ? 0.6 : 0.4, 0.33)
            let hand = image(.spread, mirrored: mirrored, shift: -88)
            XCTAssertNil(hand.pose(near: pen, continuing: false))
            XCTAssertNotNil(hand.pose(near: pen, continuing: true))
        }
    }

    func testOpenHandCarryingPencilDoesNotDragCanvas() throws {
        for mirrored in [false, true] {
            let pen = Point(mirrored ? 0.58 : 0.42, 0.18)
            let hand = image(.open, mirrored: mirrored).pose(near: pen, continuing: true)
            XCTAssertFalse(try XCTUnwrap(hand).touching)
        }
    }

    func testWideSpreadRequiresThumbPadBeyondTheEdge() throws {
        for mirrored in [false, true] {
            let pen = Point(mirrored ? 0.35 : 0.65, 0.26)
            let grip = try XCTUnwrap(image(.wide, mirrored: mirrored).pose(near: pen, continuing: true))
            let thumb = try XCTUnwrap(grip.thumb)
            XCTAssertEqual(abs(grip.index.x - thumb.x), 71.0/320, accuracy: 0.001)
            XCTAssertFalse(grip.tucked)
            XCTAssertNil(image(.ledge, mirrored: mirrored).pose(near: pen, continuing: true))
        }
    }

    func testPanFollowsTiltedPencilOnlyAfterAcquiringGrip() throws {
        var tracker = FingerTracker()
        let frame = image(.point, shallowShadow: true)
        let tilted = Point(0.53, 130.0/240)
        XCTAssertNil(tracker.track(pen: tilted, time: 0) { frame })
        XCTAssertNotNil(tracker.track(pen: Point(0.53, 80.0/240), time: 0.03) { frame })
        let hand = try XCTUnwrap(tracker.track(pen: tilted, time: 0.06) { frame })
        XCTAssertTrue(hand.touching)
        let raised = image(.point, touching: false, shallowShadow: true)
        XCTAssertFalse(try XCTUnwrap(tracker.track(pen: tilted, time: 0.09) { raised }).touching)
    }

    func testLiftReleasesPanAndRetouchStartsAtNewLocation() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        for mirrored in [false, true] {
            var nav = HandNavigation()
            var view = Viewport()
            let pen = Point(mirrored ? 0.35 : 0.65, 0.26)
            for (i, x) in [0, 12, 31, 48, 55, 56, 42].enumerated() {
                let down = !(2...4).contains(i)
                let frame = image(.point, mirrored: mirrored, shift: x, touching: down)
                let hand = try XCTUnwrap(frame.pose(near: pen, continuing: true))
                XCTAssertEqual(hand.touching, down)
                let before = view
                view = nav.update([hand], at: Double(i)/30, map: map, view: view)
                if i == 1 || i == 6 {
                    XCTAssertEqual(nav.mode, .pan)
                    XCTAssertNotEqual(view, before)
                } else {
                    XCTAssertNil(nav.mode)
                    XCTAssertEqual(view, before)
                }
            }
        }
    }

    func testResettingSpreadInAirDoesNotUndoZoom() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        let pen = Point(0.65, 0.26)
        var time = 0.0
        func step(_ pose: Pose, touching: Bool) throws {
            let hand = try XCTUnwrap(image(pose, touching: touching).pose(near: pen, continuing: true))
            view = nav.update([hand], at: time, map: map, view: view)
            time += 1.0/30
        }
        try step(.pinch, touching: true)
        try step(.spread, touching: true)
        let first = view
        XCTAssertGreaterThan(first.scale, 1)
        try step(.spread, touching: false)
        try step(.pinch, touching: false)
        XCTAssertNil(nav.mode)
        try step(.pinch, touching: true)
        XCTAssertEqual(view, first)
        try step(.spread, touching: true)
        XCTAssertEqual(view.scale, first.scale * first.scale, accuracy: 0.0001)
    }

    func testUprightPencilAndThumbUnderIndex() throws {
        for mirrored in [false, true] {
            let frame = image(.aligned, mirrored: mirrored)
            let x = Double(mirrored ? 319-132 : 132)/320
            let hand = try XCTUnwrap(frame.pose(near: Point(x,35.0/240), continuing: false))
            XCTAssertTrue(hand.touching)
            XCTAssertTrue(hand.tucked)
            let thumb = try XCTUnwrap(hand.thumb)
            XCTAssertEqual(abs(thumb.x - hand.index.x), 3.0/320, accuracy: 0.001)
            XCTAssertGreaterThan(thumb.y, hand.index.y)
            // A pencil tip level with the hand still needs a separate index.
            XCTAssertNil(frame.pose(near: Point(x,70.0/240), continuing: false))
        }
    }

    func testFastPanCanCrossLastPencilPositionDuringBlur() throws {
        for mirrored in [false, true] {
            var tracker = FingerTracker()
            let pen = Point(Double(mirrored ? 319-155 : 155)/320, 0.3)
            for i in 0...4 {
                let frame = image(.point, mirrored: mirrored, shift: 20*i)
                let hand = try XCTUnwrap(tracker.track(pen: i == 0 ? pen : nil, time: Double(i)/30) { frame })
                let x = 120 + 20*i
                XCTAssertEqual(hand.index.x, Double(mirrored ? 319-x : x)/320, accuracy: 0.001)
                XCTAssertNil(hand.thumb)
            }
        }
    }

    func testTuckedThumbDepthJitterDuringSwipeDoesNotZoom() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        let positions = [(132,90), (131,76), (135,74), (151,82), (170,68),
                         (184,76), (188,64), (188,86), (188,90)]
        for (i, pair) in positions.enumerated() {
            let index = Point(Double(pair.0)/320, 0.42)
            let thumb = index + Point(-0.035, Double(pair.1)/240)
            let pose = HandPose(index: index, thumb: thumb, outline: true, tucked: true)
            view = nav.update([pose], at: Double(i)/30, map: map, view: view)
            if i > 0 { XCTAssertEqual(nav.mode, .pan) }
            XCTAssertEqual(view.scale, 1)
        }
        XCTAssertGreaterThan(view.offset.x, 190)
    }

    func testTuckedGripDuringLeftDragStaysInPan() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        // Desk View 5EEFE at 13.57 s. The contour alternates between
        // the thumb and the palm as the pencil rotates during a drag.
        let samples = [(174,112,0,70), (172,111,-1,70), (167,112,-6,96),
                       (161,112,-4,64), (153,112,-6,98), (148,113,-5,62)]
        for stride in [1, 2] {
            var nav = HandNavigation()
            var view = Viewport()
            for (i, p) in samples.enumerated() where i % stride == 0 {
                let index = Point(Double(p.0)/320, Double(p.1)/240)
                let thumb = index + Point(Double(p.2)/320, Double(p.3)/240)
                let pose = HandPose(index: index, thumb: thumb, outline: true, tucked: true)
                view = nav.update([pose], at: Double(i)/30, map: map, view: view)
                XCTAssertEqual(view.scale, 1)
            }
            XCTAssertLessThan(view.offset.x, -60)
        }
    }

    func testWindowShapePreservesPinchGainAndScreenPivot() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        let index = Point(0.52, 0.4)
        let thumb = Point(0.42, 0.58)
        let center = try XCTUnwrap(map.project((index + thumb)/2).flatMap(ToolStrip.canvas))
        func spread(_ layout: CanvasLayout) -> Double {
            var nav = HandNavigation()
            var view = Viewport()
            for (i, dy) in [0.0, 0.08, 0.16].enumerated() {
                let pose = HandPose(index: index, thumb: thumb + Point(0, dy), outline: true)
                view = nav.update([pose], at: Double(i)/30, map: map, view: view, layout: layout)
            }
            let pivot = layout.screen(center)
            XCTAssertLessThan((view.screen(pivot) - pivot).length, 0.001)
            XCTAssertGreaterThan(view.scale, 1.1)
            return view.scale
        }
        XCTAssertEqual(spread(CanvasLayout()), spread(CanvasLayout(CGSize(width: 815, height: 682))),
                       accuracy: 0.0001)
    }

    func testSlowPanSurvivesThumbBecomingVisible() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        for i in 0...12 {
            let index = Point(Double(210 - 4*i)/320, 0.35)
            let thumb = index + Point(Double(i < 6 ? -12 : -16)/320, Double(i == 10 ? 68 : 60)/240)
            let hand = HandPose(index: index, thumb: thumb, outline: true, tucked: i < 6)
            view = nav.update([hand], at: Double(i)/30, map: map, view: view)
            if i > 0 { XCTAssertEqual(nav.mode, .pan) }
            XCTAssertEqual(view.scale, 1)
        }
        XCTAssertLessThan(view.offset.x, -150)
    }

    func testClosingThumbAndIndexCanPinchBeforeOutlinesMerge() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        for (i, gap) in [106,94,86,64].enumerated() {
            let y = 66 + (106 - gap)/2
            let hand = HandPose(index: Point(0.45, Double(y)/240),
                                thumb: Point(0.38, Double(y+gap)/240), outline: true, tucked: true)
            view = nav.update([hand], at: Double(i)/30, map: map, view: view)
        }
        XCTAssertEqual(nav.mode, .zoom)
        XCTAssertLessThan(view.scale, 0.9)
    }

    func testMovingBothFingersSidewaysDoesNotZoomOnLanding() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        let first = HandPose(index: Point(0.35,0.42), thumb: Point(0.24,0.84), outline: true)
        let next = HandPose(index: Point(0.38,0.43), thumb: Point(0.28,0.83), outline: true)
        let view = nav.update([first], at: 0, map: map, view: Viewport())
        XCTAssertEqual(nav.update([next], at: 0.033, map: map, view: view), view)
    }

    func testVerticalSpreadCanStartWithThumbBesidePencil() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        for (i, gap) in [0.22, 0.225, 0.26, 0.33, 0.40].enumerated() {
            let pose = HandPose(index: Point(0.5,0.35), thumb: Point(0.47,0.35+gap),
                                outline: true, tucked: true)
            view = nav.update([pose], at: Double(i)/30, map: map, view: view)
            if i == 1 { XCTAssertEqual(view, Viewport()) }
        }
        XCTAssertEqual(nav.mode, .zoom)
        XCTAssertGreaterThan(view.scale, 1.25)
    }

    func testTuckedThumbKeepsPanningUntilItMovesTowardIndex() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        for mirrored in [false, true] {
            var nav = HandNavigation()
            var view = Viewport()
            let pen = Point(mirrored ? 0.35 : 0.65, 0.26)
            func step(_ pose: Pose, _ i: Int) throws {
                let frame = image(pose, mirrored: mirrored, shift: i*5)
                let hand = try XCTUnwrap(frame.pose(near: pen, continuing: true))
                view = nav.update([hand], at: Double(i)/30, map: map, view: view)
            }
            try step(.point, 0)
            try step(.point, 1)
            for i in 2...7 {
                let before = view
                try step(.tucked, i)
                XCTAssertEqual(nav.mode, .pan)
                XCTAssertGreaterThan(abs(view.offset.x - before.offset.x), 10)
                XCTAssertEqual(view.scale, 1)
            }
            try step(.pinch, 8)
            XCTAssertEqual(nav.mode, .zoom)
            XCTAssertLessThan(view.scale, 1)
            let pinched = view
            for i in 9...12 { try step(.tucked, i) }
            XCTAssertEqual(nav.mode, .pan)
            XCTAssertEqual(view.scale, pinched.scale)
            XCTAssertGreaterThan(abs(view.offset.x - pinched.offset.x), 10)
        }
    }

    func testOnlyEstablishedGripCanFollowIndexToBottomEdge() throws {
        let pen = Point(0.6,0.6)
        let cropped = image(.point, tipY: 175)
        XCTAssertNil(cropped.pose(near: pen, continuing: false))
        var tracker = FingerTracker()
        XCTAssertNotNil(tracker.track(pen: pen, time: 1) { image(.point, tipY: 160) })
        let hand = try XCTUnwrap(tracker.track(pen: pen, time: 1.03) { cropped })
        XCTAssertEqual(hand.index.y, 175.0/240, accuracy: 0.001)
        XCTAssertNil(hand.thumb)
        XCTAssertNil(tracker.track(pen: pen, time: 1.3) { cropped })
    }

    func testOpeningThumbDuringPinchLiftDoesNotReverseZoom() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        // Desk View 5EEFE, 26.54–26.90 s. The finger retreats before
        // its shadow separates and the thumb opens for the next pinch.
        func step(_ frame: Int, _ y: Double, _ dx: Double, _ dy: Double) {
            let index = Point(0.5, y/240)
            let thumb = index + Point(dx/320, dy/240)
            let pose = HandPose(index: index, thumb: thumb, outline: true)
            view = nav.update([pose], at: Double(frame)/30, map: map, view: view)
        }
        step(0, 80, -35, 90)
        step(1, 90, -26, 66)
        step(2, 98, -16, 34)
        step(3, 100, -12, 24)
        step(4, 100, -11, 22)
        XCTAssertLessThan(view.scale, 0.8)
        let closed = view
        step(5, 105, -11, 22)
        step(6, 111, -12, 28)
        step(7, 114, -18, 44)
        step(8, 112, -25, 64)
        XCTAssertEqual(view, closed)
        // A real reversal with the index still planted should respond.
        step(9, 98, -31, 80)
        XCTAssertGreaterThan(view.scale, closed.scale)
    }

    func testLiftingClosedPinchDoesNotDragCanvas() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        let index = Point(0.45,0.48)
        for thumb in [Point(0.39,0.65), index] {
            let hand = HandPose(index: index, thumb: thumb, outline: true)
            view = nav.update([hand], at: thumb == index ? 1.03 : 1, map: map, view: view)
        }
        let closed = view
        XCTAssertLessThan(closed.scale, 1)
        for i in 1...11 {
            let y = Double(min(i,12-i)) * 0.025
            let hand = HandPose(index: index + Point(0,y), outline: true)
            view = nav.update([hand], at: 1.03 + Double(i)/30, map: map, view: view)
            XCTAssertEqual(view, closed)
        }
        view = nav.update([], at: 1.55, map: map, view: view)
        XCTAssertNil(nav.mode)
        XCTAssertEqual(view, closed)
    }

    func testBareIndexWithCroppedWristAndNoPen() throws {
        for mirrored in [false, true] {
            var tracker = FingerTracker()
            let point = try XCTUnwrap(tracker.track(pen: nil, time: 0) {
                image(.point, mirrored: mirrored, palm: true)
            })
            XCTAssertNil(point.thumb)
            let spread = try XCTUnwrap(tracker.track(pen: nil, time: 0.03) {
                image(.spread, mirrored: mirrored, palm: true)
            })
            XCTAssertNotNil(spread.thumb)
            XCTAssertEqual(point.index, spread.index)
            XCTAssertNil(tracker.track(pen: nil, time: 0.06) { image(.fist) })
        }
    }

    func testMergedPinchKeepsPivotUntilIndexSweeps() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var nav = HandNavigation()
        var view = Viewport()
        func step(_ time: Double, _ index: Double, thumb: Double? = nil) {
            let hand = HandPose(index: Point(index,0.4), thumb: thumb.map { Point(index,$0) }, outline: true)
            view = nav.update([hand], at: time, map: map, view: view)
        }
        step(1,0.5,thumb:0.6)
        step(1.03,0.5,thumb:0.75)
        let zoomed = view
        let pivot = nav.pointer
        step(1.06,0.51)
        step(1.09,0.50)
        view = nav.update([], at: 1.12, map: map, view: view)
        XCTAssertEqual(nav.mode, .zoom)
        XCTAssertEqual(view, zoomed)
        step(1.15,0.51,thumb:0.55)
        XCTAssertEqual(nav.pointer, pivot)
        XCTAssertLessThan(view.scale, zoomed.scale)
        step(1.18,0.51)
        step(1.21,0.55)
        XCTAssertEqual(nav.mode, .pan)
        XCTAssertEqual(nav.pointer?.y ?? 0, try XCTUnwrap(map.project(Point(0.55,0.4))).y * Motion.paper.y, accuracy: 0.01)
    }

    func testCroppedHandsPanAndZoomWhileHoldingPencil() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        for mirrored in [false, true] {
            let pen = Point(mirrored ? 0.4 : 0.6, 0.26)
            var tracker = FingerTracker()
            var navigation = HandNavigation()
            var view = Viewport()
            func move(_ pose: Pose, _ time: Double, shift: Int = 0) throws {
                let hand = try XCTUnwrap(tracker.track(pen: pen, time: time) {
                    image(pose, mirrored: mirrored, shift: shift)
                })
                view = navigation.update([hand], at: time, map: map, view: view)
            }
            try move(.point, 1)
            try move(.point, 1.03, shift: 12)
            XCTAssertEqual(navigation.mode, .pan)
            XCTAssertGreaterThan(view.offset.x * (mirrored ? -1 : 1), 15)
            XCTAssertEqual(view.scale, 1)
            try move(.pinch, 1.06)
            try move(.spread, 1.09)
            XCTAssertEqual(navigation.mode, .zoom)
            XCTAssertGreaterThan(view.scale, 1)
            let peak = view.scale
            try move(.pinch, 1.12)
            XCTAssertEqual(navigation.mode, .zoom)
            XCTAssertLessThan(view.scale, peak)
            XCTAssertNil(tracker.track(pen: pen, time: 1.15) { image(.fist) })
        }
    }

    func testThumbCannotReplaceLostPencilOrKeepGestureAliveForever() throws {
        var tracker = FingerTracker()
        let spread = image(.spread)
        XCTAssertNil(tracker.track(pen: nil, time: 1) { spread })
        let first = try XCTUnwrap(tracker.track(pen: Point(0.66,0.25), time: 1.03) { spread })
        XCTAssertNotNil(first.thumb)
        for i in 1...10 {
            let thumb = i == 6 ? first.thumb : nil
            XCTAssertEqual(tracker.track(pen: thumb, time: 1.03 + Double(i)*0.04) { spread }?.thumb, first.thumb)
        }
        XCTAssertNil(tracker.track(pen: nil, time: 1.47) { spread })
    }

    func testZoomKeepsItsAnchorWhenThumbCrossesDeskBoundary() throws {
        let map = try XCTUnwrap(DeskMap(DeskMap.standard))
        var navigation = HandNavigation()
        let index = Point(0.45,0.58)
        let first = HandPose(index: index, thumb: Point(0.4,0.78))
        let second = HandPose(index: index, thumb: Point(0.4,0.9))
        let initial = navigation.update([first], at: 1, map: map, view: Viewport())
        let zoom = navigation.update([second], at: 1.03, map: map, view: initial)
        let desk = try XCTUnwrap(map.project(Point(0.425,0.68)))
        let center = Point(desk.x * 1100 - 100, desk.y * 625)
        XCTAssertEqual(navigation.mode, .zoom)
        XCTAssertGreaterThan(zoom.scale, 1)
        XCTAssertEqual((zoom.screen(center) - center).length, 0, accuracy: 0.0001)
    }
}
