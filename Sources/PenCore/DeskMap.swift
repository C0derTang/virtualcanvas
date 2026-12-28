import Foundation

public typealias Point = SIMD2<Double>

extension Point {
    public var length: Double { hypot(x, y) }
    public var onPage: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

/// Top-left origin, in normalized camera and paper coordinates.
public struct DeskMap {
    // Extend the writing area towards the right camera edge. Moving
    // the left edge by 1/10 as much keeps the 1:10 strip divider fixed.
    public static let standard: [Point] = [
        Point(0.076, 0.15), Point(0.96, 0.15), Point(0.96, 0.85), Point(0.076, 0.85)
    ]
    private let forward: [Double]
    private let inverse: [Double]

    public init?(_ corners: [Point]) {
        guard corners.count == 4, corners.allSatisfy({ $0.onPage }) else { return nil }
        func cross(_ u: Point, _ v: Point) -> Double { u.x * v.y - u.y * v.x }
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4], c = corners[(i + 2) % 4]
            guard cross(b - a, c - b) > 0.01 else { return nil }
        }
        // Fit unit square -> quadrilateral, then invert by adjugate.
        let p = corners[0], q = corners[1], r = corners[2], s = corners[3]
        let u = q - r, v = s - r, w = p - q + r - s
        let g = cross(w, v) / cross(u, v), h = cross(u, w) / cross(u, v)
        let colX = q * (1 + g) - p, colY = s * (1 + h) - p
        let a = colX.x, b = colY.x, c = p.x, d = colX.y, e = colY.y, f = p.y
        forward = [a, b, c, d, e, f, g, h, 1]
        inverse = [
            e - f*h, c*h - b, b*f - c*e,
            f*g - d, a - c*g, c*d - a*f,
            d*h - e*g, b*g - a*h, a*e - b*d
        ]
    }

    public func project(_ point: Point) -> Point? {
        transform(point, using: inverse)
    }

    public func cameraPoint(_ point: Point) -> Point? {
        transform(point, using: forward)
    }

    private func transform(_ point: Point, using m: [Double]) -> Point? {
        let x = point.x, y = point.y
        let z = m[6]*x + m[7]*y + m[8]
        guard abs(z) > 1e-10 else { return nil }
        let mapped = Point(m[0]*x + m[1]*y + m[2], m[3]*x + m[4]*y + m[5]) / z
        guard mapped.x >= -1e-8, mapped.y >= -1e-8,
              mapped.x <= 1.00000001, mapped.y <= 1.00000001 else { return nil }
        return Point(min(1, max(0, mapped.x)), min(1, max(0, mapped.y)))
    }
}
