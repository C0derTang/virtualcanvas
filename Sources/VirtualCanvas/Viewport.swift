import CoreGraphics
import PenCore

/// Ink stays in world coordinates. Input and the cursor use a fixed-size
/// viewport, irrespective of the window size or how far the user has panned.
struct Viewport: Equatable {
    static let center = Motion.paper / 2
    static let page = CGRect(x: 0, y: 0, width: Motion.paper.x, height: Motion.paper.y)
    let scale: Double
    let offset: Point

    init(scale: Double = 1, offset: Point = .zero) {
        self.scale = scale
        self.offset = offset
    }

    func world(_ point: Point) -> Point { (point - offset) / scale }
    func screen(_ point: Point) -> Point { point * scale + offset }

    func panned(by delta: Point) -> Self {
        Self(scale: scale, offset: offset + delta)
    }

    func zoomed(by factor: Double, at anchor: Point) -> Self {
        guard factor.isFinite, factor > 0 else { return self }
        // Fit can take a very large drawing below the normal zoom range.
        let next = max(min(1/32.0, scale), min(32, scale * factor))
        return Self(scale: next, offset: anchor - world(anchor) * next)
    }

    static func fitting(_ bounds: CGRect, maximum: Double = 4) -> Self {
        guard !bounds.isEmpty else { return Self() }
        let ratio = min(page.width/bounds.width, page.height/bounds.height)
        let scale = min(maximum, 0.92 * ratio)
        return Self(scale: scale, offset: center - Point(bounds.midX, bounds.midY) * scale)
    }
}
