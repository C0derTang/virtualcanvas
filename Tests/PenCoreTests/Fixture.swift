import Foundation
import PenCore

/// Padded BGRA rows, a tapered gray pen and a separate variable shadow.
struct Fixture {
    static let stride = 320*4 + 32
    let bytes: Data
    let point: Point

    init(_ x: Int?, strength: Int = 55, exposure: Int = 0, gap: Int = 0,
         shadowWidth: Int = 6, side: Int = 1, shadowBelow: Int = 0) {
        let base = 206 + exposure
        var data = Data(repeating: UInt8(base), count: Self.stride * 240)
        point = Point((Double(x ?? 90)+0.5)/320, 90.5/240)
        if let x {
            for dy in 0..<shadowBelow {
                for dx in 0..<shadowWidth {
                    let start = (91+dy)*Self.stride + (x+side*dx)*4
                    for i in 0...2 { data[start+i] = UInt8(base-strength) }
                }
            }
            for d in 0...25 {
                let half = 1 + min(d/3,6)
                for dx in -half...half+gap+shadowWidth {
                    if dx > half && dx <= half + gap { continue }
                    let start = (90-d)*Self.stride + (x+side*dx)*4
                    let gray = dx <= half ? 36 + exposure : base - strength
                    for i in 0...2 { data[start+i] = UInt8(gray) }
                }
            }
        }
        bytes = data
    }

    func frame<T>(_ use: (Frame) -> T) -> T {
        bytes.withUnsafeBytes {
            use(Frame(width: 320, height: 240, stride: Self.stride,
                      bytes: $0.baseAddress!.assumingMemoryBound(to: UInt8.self)))
        }
    }

    var sample: TipSample? { frame { TipSample($0, at: point) } }

    static func profile() throws -> PenProfile {
        try PenProfile(touching: Fixture(90).sample!, lifted: Fixture(90, strength: 0).sample!)
    }
}
