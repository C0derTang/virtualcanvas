import Foundation

/// Points are measured in logical paper units (1000 x 625).
public struct Motion {
    public static let paper = Point(1000, 625)
    private var lastTime = 0.0
    private var velocity = Point.zero
    public private(set) var ink: Point?
    public private(set) var preview: Point?

    public init() {}

    public mutating func push(_ point: Point, time: Double, continuous: Bool, lead: Double) {
        let raw = point * Self.paper
        let dt = time - lastTime
        lastTime = time
        guard continuous, let previous = ink, dt > 0, dt < 0.095 else {
            velocity = .zero
            ink = raw
            preview = raw
            return
        }
        let delta = raw - previous
        let gain = 1 - exp(-dt * (13 + min(240, delta.length * 12)))
        let filtered = previous + delta * gain
        let speed = (filtered - previous) / dt
        let agreement = speed.x * velocity.x + speed.y * velocity.y
        velocity = agreement > 0 ? speed * 0.75 + velocity * 0.25 : speed
        let extensionVector = velocity * min(lead, dt) * min(1, delta.length / 6)
        let tip = filtered + extensionVector * min(1, 22 / max(0.01, extensionVector.length))
        ink = filtered
        preview = (tip / Self.paper).onPage ? tip : filtered
    }
}
