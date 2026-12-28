import XCTest
import PenCore

final class MotionTests: XCTestCase {
    private let noise = [0.0, 2, -2, 1, -1, 2, 2, -1, -2, 1, 0, -2, 1]

    private func trace(_ points: [Point]) -> [Point] {
        var motion = Motion()
        var result = [Point]()
        for (i, point) in points.enumerated() {
            motion.push(point / Motion.paper, time: Double(i)/30, continuous: i > 0, lead: 0.016)
            if let refined = motion.refined { result[i-1] = refined }
            result.append(motion.ink!)
        }
        return result
    }

    private func rms(_ errors: [Double]) -> Double {
        sqrt(errors.reduce(0) { $0 + $1*$1 } / Double(errors.count))
    }

    func testStraightLineRejectsSidewaysJitterAtDrawingSpeed() {
        let points = (0..<80).map { Point(50 + 10*Double($0), 200 + noise[$0 % noise.count]) }
        let ink = trace(points)
        XCTAssertLessThan(rms(ink.map { $0.y - 200 }), 0.8)
        XCTAssertLessThan(zip(ink, points).map { abs($0.x - $1.x) }.max()!, 2)
    }

    func testArcSuppressesNoiseWithoutFlatteningCurve() {
        let center = Point(500,300)
        let points = (0..<80).map { i -> Point in
            let angle = 0.082 * Double(i)
            let radius = 135 + noise[i % noise.count]
            return center + Point(cos(angle), sin(angle)) * radius
        }
        let ink = trace(points)
        XCTAssertLessThan(rms(ink.map { ($0 - center).length - 135 }), 0.85)
        XCTAssertLessThan(zip(ink, points).map { ($0 - $1).length }.max()!, 4)
    }

    func testSharpCornerAndStop() {
        var points = (0...10).map { Point(100 + 24*Double($0), 200) }
        points += (1...10).map { Point(340, 200 + 24*Double($0)) }
        points += Array(repeating: Point(340,440), count: 5)
        let ink = trace(points)
        XCTAssertLessThan((ink[10] - points[10]).length, 2)
        XCTAssertLessThan((ink[20] - points[20]).length, 2)
        XCTAssertLessThan((ink.last! - points.last!).length, 0.5)
    }

    func testDisabledSmoothingAndTrackingBreaks() {
        var motion = Motion()
        for i in 0...5 {
            let p = Point(0.25 + Double(i)*0.01, i.isMultiple(of: 2) ? 0.4 : 0.41)
            motion.push(p, time: Double(i)/30, continuous: true, lead: 0, smoothing: 0)
            XCTAssertEqual(motion.ink, p * Motion.paper)
            XCTAssertEqual(motion.preview, motion.ink)
            XCTAssertNil(motion.refined)
        }
        for (time, continuous) in [(0.2, false), (0.5, true), (0.5, true)] {
            let p = Point(time, 0.2)
            motion.push(p, time: time, continuous: continuous, lead: 0.025)
            XCTAssertEqual(motion.ink, p * Motion.paper)
            XCTAssertEqual(motion.preview, motion.ink)
            XCTAssertNil(motion.refined)
            motion.push(Point(time + 0.01, 0.2), time: time + 0.03, continuous: true, lead: 0)
            XCTAssertNil(motion.refined, "Never revise the start of a new stroke")
        }
    }

    func testCursorDoesNotKeepFlyingForwardOnReversal() {
        var motion = Motion()
        for (i, x) in [100.0,140,180,220,215].enumerated() {
            motion.push(Point(x, 200) / Motion.paper, time: Double(i)/30, continuous: true, lead: 0.025)
        }
        XCTAssertLessThanOrEqual(motion.preview!.x, motion.ink!.x)
    }
}
