import CoreGraphics
import PenCore

/// Extend the visible area past the original page to fill the window.
/// Keep equal scales on both axes, with the origin page centered.
struct CanvasLayout {
    let scale: Double
    let size: Point
    var origin: Point { (Motion.paper - size) / 2 }
    var rect: CGRect {
        CGRect(x: origin.x, y: origin.y, width: size.x, height: size.y)
    }

    init(_ bounds: CGSize = Viewport.page.size) {
        guard bounds.width > 0, bounds.height > 0 else {
            scale = 1
            size = Motion.paper
            return
        }
        scale = min(bounds.width / Motion.paper.x, bounds.height / Motion.paper.y)
        size = Point(bounds.width, bounds.height) / scale
    }

    func screen(_ unit: Point) -> Point { origin + unit * size }
    var transform: CGAffineTransform {
        CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -origin.x, y: -origin.y)
    }
}


struct Viewport: Equatable {
    static let maximumScale = 32.0
    static let minimumScale = 1 / maximumScale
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
        let next = max(min(Self.minimumScale, scale), min(Self.maximumScale, scale * factor))
        guard next != scale else { return self }
        return Self(scale: next, offset: anchor - world(anchor) * next)
    }

    /// Use proportional pinch motion near 100%. Beyond 2×, add the
    /// same amount of magnification per spread instead of compounding it.
    /// Mirror this below 50%. Applying the inverse motion retraces the
    /// same curve even when a gesture crosses one of the boundaries.
    func pinched(by factor: Double, at anchor: Point, sensitivity: Double = 1) -> Self {
        guard factor.isFinite, factor > 0, factor != 1 else { return self }
        let boundary = log(2.0)
        let magnitude = max(scale, 1 / scale)
        let distance = magnitude <= 2 ? log(magnitude) : boundary + (magnitude / 2 - 1)
        // Scale the logarithmic change so opposite pinches still cancel.
        let target = (scale < 1 ? -distance : distance) + log(factor) * sensitivity
        let magnification = abs(target) <= boundary
            ? exp(abs(target)) : 2 * (1 + abs(target) - boundary)
        let next = target < 0 ? 1 / magnification : magnification
        return zoomed(by: next / scale, at: anchor)
    }

    static func fitting(_ bounds: CGRect, maximum: Double = 4) -> Self {
        guard !bounds.isEmpty else { return Self() }
        let ratio = min(page.width/bounds.width, page.height/bounds.height)
        let scale = min(maximum, 0.92 * ratio)
        return Self(scale: scale, offset: center - Point(bounds.midX, bounds.midY) * scale)
    }
}
