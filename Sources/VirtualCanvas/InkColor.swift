import SwiftUI

/// Keep hue and saturation even at black, where RGB loses both.
struct InkColor: Equatable {
    let hue: Double
    let saturation: Double
    let brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = min(1, max(0, hue))
        self.saturation = min(1, max(0, saturation))
        self.brightness = min(1, max(0, brightness))
    }

    init?(hex: String, fallbackHue: Double = 0) {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.first == "#" { digits.removeFirst() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let v = Int(digits, radix: 16) else { return nil }
        self.init(rgb: NSColor(srgbRed: Double(v >> 16) / 255, green: Double((v >> 8) & 255) / 255,
                               blue: Double(v & 255) / 255, alpha: 1), fallbackHue: fallbackHue)
    }

    init(rgb: NSColor, fallbackHue: Double = 0) {
        let c = rgb.usingColorSpace(.sRGB) ?? .black
        self.init(hue: c.saturationComponent == 0 ? fallbackHue : c.hueComponent,
                  saturation: c.saturationComponent, brightness: c.brightnessComponent)
    }

    var hex: String {
        let c = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        func byte(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    // Quantize once so entering a hex value, sampling and dragging agree
    // when the bucket checks for a same-color fill. White is the paper.
    var ink: CGColor {
        let hex = self.hex
        if hex == "FFFFFF" { return CGColor(gray: 1, alpha: 1) }
        return NSColor(Color(hex: hex)).cgColor
    }
}
