import XCTest
@testable import PenCore

final class PenCoreTests: XCTestCase {
    func testPerspective() throws {
        let corners = [Point(0.25,0.1), Point(0.75,0.1), Point(1,0.9), Point(0,0.9)]
        let map = try XCTUnwrap(DeskMap(corners))
        for (i, point) in [Point(0,0), Point(1,0), Point(1,1), Point(0,1)].enumerated() {
            XCTAssertEqual((try XCTUnwrap(map.project(corners[i])) - point).length, 0, accuracy: 1e-6)
        }
        let center = try XCTUnwrap(map.project(Point(0.5, 0.1+0.8/3)))
        XCTAssertEqual((center - Point(0.5,0.5)).length, 0, accuracy: 1e-6)
        XCTAssertNil(map.project(Point(0,0)))
        XCTAssertNil(DeskMap(corners.reversed()))
        XCTAssertNil(DeskMap([corners[0], corners[1], corners[3], corners[2]]))
        XCTAssertNil(DeskMap(Array(repeating: .zero, count: 4)))
    }

    func testPlainNibMovesAndLifts() throws {
        let profile = try Fixture.profile()
        let tracker = Tracker()
        func track(_ x: Int?, _ n: Int, strength: Int = 55, exposure: Int = 0) -> Reading? {
            Fixture(x, strength: strength, exposure: exposure).frame {
                tracker.track($0, profile: profile, time: Double(n)/30)
            }
        }
        let start = try XCTUnwrap(track(90,0))
        XCTAssertFalse(start.continuous)
        XCTAssertGreaterThan(start.contact, 0.8)
        let moving = try XCTUnwrap(track(101,1,exposure: -22))
        XCTAssertTrue(moving.continuous)
        XCTAssertEqual(moving.position.x, 101.5/320, accuracy: 0.005)
        XCTAssertGreaterThan(moving.contact, 0.8)
        let raised = try XCTUnwrap(track(107,2,strength: 0,exposure: 12))
        XCTAssertTrue(raised.continuous)
        XCTAssertLessThan(raised.contact, 0.2)
        XCTAssertLessThan(try XCTUnwrap(track(107,3,strength: 10)).contact, 0.35)
        XCTAssertGreaterThan(try XCTUnwrap(track(107,4)).contact, 0.8, "Motion is not needed to detect a tap")
        XCTAssertNil(track(nil,5))
        XCTAssertFalse(try XCTUnwrap(track(110,6)).continuous)
        XCTAssertFalse(try XCTUnwrap(track(225,7)).continuous)
        XCTAssertFalse(try XCTUnwrap(track(230,20)).continuous)
    }

    func testBroadShadowAndImpreciseLiftClick() throws {
        // The pen and shadow together cover over half the crop.
        let down = Fixture(90, strength: 64, exposure: -15, shadowWidth: 22, shadowBelow: 15)
        let up = Fixture(105, strength: 0, exposure: 10)
        let first = try XCTUnwrap(down.sample)
        XCTAssertEqual(first.background, 191)
        let raised = try XCTUnwrap(up.frame {
            TipSample($0, at: up.point + Point(6.0/320, -4.0/240))
        })
        let profile = try PenProfile(touching: first, lifted: raised)
        let tracker = Tracker()
        for (index, fixture) in [down, up, down].enumerated() {
            let reading = try XCTUnwrap(fixture.frame {
                tracker.track($0, profile: profile, time: Double(index)/30)
            })
            XCTAssertEqual(reading.contact >= 0.65, index != 1)
            XCTAssertEqual(reading.position.x, fixture.point.x, accuracy: 1.5/320)
        }
    }

    func testGapMattersMoreThanAverageDarkness() throws {
        let profile = try Fixture.profile()
        let tracker = Tracker()
        for (n, gap) in [0, 2, 3, 4, 0].enumerated() {
            let fixture = Fixture(110+n*3, strength: gap == 0 ? 29 : 72, gap: gap)
            let reading = try XCTUnwrap(fixture.frame {
                tracker.track($0, profile: profile, time: Double(n)/30)
            })
            if gap == 0 {
                XCTAssertEqual(reading.gap?.pixels, 0)
                XCTAssertGreaterThan(reading.contact, 0.65, "A lighter attached shadow should draw")
            } else {
                XCTAssertGreaterThan(try XCTUnwrap(reading.gap).pixels, 0)
                XCTAssertLessThan(reading.contact, 0.5, "A visible gap of \(gap) px should end ink immediately")
            }
        }
    }

    func testLiftWithDarkShadowOnEitherSide() throws {
        for side in [-1, 1] {
            let down = try XCTUnwrap(Fixture(90, side: side).sample)
            let up = try XCTUnwrap(Fixture(90, gap: 6, side: side).sample)
            let profile = try PenProfile(touching: down, lifted: up)
            let tracker = Tracker()
            for (n, gap) in [0, 1, 2, 3, 0].enumerated() {
                let fixture = Fixture(90, exposure: n*5 - 12, gap: gap, side: side)
                let reading = try XCTUnwrap(fixture.frame {
                    tracker.track($0, profile: profile, time: Double(n)/30)
                })
                let measurement = try XCTUnwrap(reading.gap)
                XCTAssertTrue(measurement.nib.onPage && measurement.shadow.onPage)
                XCTAssertGreaterThan(Double(side) * (measurement.shadow.x - measurement.nib.x), 0)
                if gap > 0 {
                    XCTAssertGreaterThan(measurement.pixels, 0)
                    XCTAssertEqual(reading.contact, 0)
                } else {
                    XCTAssertEqual(measurement.pixels, 0)
                    XCTAssertGreaterThan(reading.contact, 0.65)
                }
            }
        }
    }

    func testMissingShadowAndThinInkStayUp() throws {
        let profile = try Fixture.profile()
        for width in [0,1] {
            let result = try XCTUnwrap(Fixture(90, shadowWidth: width).frame {
                Tracker().track($0, profile: profile, time: 1)
            })
            XCTAssertEqual(result.contact, 0)
            XCTAssertNil(result.gap)
        }
    }

    func testRejectsBadSamples() throws {
        XCTAssertNil(Fixture(nil).sample)
        XCTAssertNil(Fixture(90).frame { TipSample($0, at: .zero) })
        let down = try XCTUnwrap(Fixture(90).sample)
        let identical = try XCTUnwrap(Fixture(115, exposure: -20).sample)
        XCTAssertThrowsError(try PenProfile(touching: down, lifted: identical)) {
            XCTAssertEqual($0 as? CalibrationError, .noShadow)
        }
        let faint = try XCTUnwrap(Fixture(90, strength: 51).sample)
        XCTAssertThrowsError(try PenProfile(touching: down, lifted: faint))
    }

    func testForecastNeverChangesInk() {
        var fast = Motion(), slow = Motion()
        for i in 0..<50 {
            let point = Point(0.1 + Double(i)/100, 0.32)
            fast.push(point, time: Double(i)/30, continuous: true, lead: 0.025)
            slow.push(point, time: Double(i)/30, continuous: true, lead: 0)
            XCTAssertEqual(fast.ink, slow.ink)
        }
        XCTAssertGreaterThan(fast.preview!.x, fast.ink!.x)
        fast.push(.zero, time: 2, continuous: false, lead: 0.025)
        XCTAssertEqual(fast.preview, .zero)
    }
}
