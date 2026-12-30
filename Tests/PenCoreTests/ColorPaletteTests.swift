import XCTest
import AppKit
@testable import PenCore
@testable import VirtualCanvas

final class ColorPaletteTests: XCTestCase {
    func testGradientEdgesAndHexRoundTrips() throws {
        let blue = 2.0 / 3
        XCTAssertEqual(InkColor(hue: blue, saturation: -1, brightness: 2).hex, "FFFFFF")
        XCTAssertEqual(InkColor(hue: blue, saturation: 2, brightness: 1).hex, "0000FF")
        let dark = InkColor(hue: blue, saturation: 0.5, brightness: -1)
        XCTAssertEqual(dark.hex, "000000")
        XCTAssertEqual(dark.hue, blue)
        XCTAssertEqual(dark.saturation, 0.5)
        XCTAssertEqual(InkColor(hex: "FFFFFF", fallbackHue: blue)?.hue, blue)
        XCTAssertEqual(InkColor(hex: " #fab621 ")?.hex, "FAB621")
        for preset in PaletteItem.presets {
            XCTAssertEqual(InkColor(hex: preset.hex)?.hex, preset.hex)
        }
        for invalid in ["", "#abc", "123XYZ", "FFFFFF00", "-10000"] {
            XCTAssertNil(InkColor(hex: invalid))
        }
    }

    @MainActor func testCustomSwatchRecallAndTools() throws {
        let p = Paper()
        let custom = try XCTUnwrap(InkColor(hex: "DAB634"))
        p.tool = .brush
        p.choose(custom)
        XCTAssertEqual(p.tool, .brush)
        XCTAssertEqual(p.title(for: .color(PaletteItem.customSlot)), "#DAB634")
        p.select(.color(0))
        XCTAssertEqual(p.selectedColor.hex, "22252B")
        p.select(.color(PaletteItem.customSlot))
        XCTAssertEqual(p.selectedColor, custom)
        p.tool = .eraser
        p.choose(try XCTUnwrap(InkColor(hex: "C4AEFA")))
        XCTAssertEqual(p.tool, .pen)
        XCTAssertEqual(p.title(for: .color(PaletteItem.customSlot)), "Lavender")
        XCTAssertFalse(p.canUndo)
    }

    @MainActor func testEyedropperAtZoomConsumesEntireCameraContact() throws {
        let p = Paper()
        p.grid = true
        p.choose(try XCTUnwrap(InkColor(hex: "D52A77")))
        p.plot(Point(150,150), from: .mouse)
        p.plot(Point(200,150), from: .mouse)
        p.lift(.mouse)
        p.navigate(to: Viewport(scale: 2, offset: Point(-40,10)))
        p.select(.tool(.fill))
        p.select(.color(0))
        p.sampling = true
        p.plot(Point(310,310), from: .camera)
        p.plot(Point(310,410), from: .camera)
        p.lift(.camera)
        XCTAssertEqual(p.selectedColor.hex, "D52A77")
        XCTAssertFalse(p.sampling)
        XCTAssertEqual(p.tool, .fill)
        p.undo()
        XCTAssertFalse(p.hasInk)
        p.sampling = true
        p.plot(Point(100,100), from: .mouse)
        p.lift(.mouse)
        XCTAssertEqual(p.selectedColor.hex, "FFFFFF")
        XCTAssertTrue(p.canRedo)
        p.plot(Point(100,100), from: .mouse)
        p.lift(.mouse)
        XCTAssertFalse(p.hasInk)
    }

    @MainActor func testColorChangeDoesNotRecolorOldFill() throws {
        let p = Paper()
        p.tool = .fill
        p.choose(try XCTUnwrap(InkColor(hex: "FFDC43")))
        p.plot(Point(300,300), from: .mouse)
        p.lift(.mouse)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(p.png())))
        // colorAt uses calibrated RGB even for an sRGB bitmap. Check the
        // actual encoded channels before any display color conversion.
        var channels = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&channels, atX: 600, y: 600)
        XCTAssertEqual(bitmap.colorSpace, .sRGB)
        XCTAssertEqual(Array(channels.prefix(3)), [255, 220, 67])
        p.choose(try XCTUnwrap(InkColor(hex: "995522")))
        p.sampling = true
        p.plot(Point(300,300), from: .mouse)
        p.lift(.mouse)
        XCTAssertEqual(p.tool, .fill)
        XCTAssertEqual(p.selectedColor.hex, "FFDC43")
        p.select(.tool(.brush))
        p.hover(Point(300,300))
        XCTAssertTrue(p.matchesFill)
    }
}
