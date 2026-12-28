import Foundation

/// Points are measured in logical paper units (1000 x 625).
public struct Motion {
    public static let paper = Point(1000, 625)
    public static let defaultSmoothing = 0.7
    private var lastTime = 0.0
    private var lastRaw = Point.zero
    private var lastStep = Point.zero
    private var lastDistance = 0.0
    private var velocity = Point.zero
    private var eraser = EraserMotion()
    public private(set) var ink: Point?
    /// The previous sample, refined once both of its neighbors are known.
    public private(set) var refined: Point?
    public private(set) var preview: Point?

    public init() {}

    public mutating func push(_ point: Point, time: Double, continuous: Bool, lead: Double,
                              smoothing: Double = Self.defaultSmoothing, band: Point? = nil, shade: Double = 0) {
        let dt = time - lastTime
        let strength = min(1, max(0, smoothing))
        let tracking = continuous && ink != nil && dt > 0 && dt < 0.095
        if !tracking || band == nil || strength == 0 { eraser = EraserMotion() }
        var raw = point * Self.paper
        if let band, strength > 0 {
            raw = eraser.update(raw, band: band * Self.paper, shade: shade, dt: dt, strength: strength, start: !tracking)
        }
        let step = raw - lastRaw
        let distance = step.length
        lastTime = time
        refined = eraser.reviseStart ? raw : nil
        defer { lastRaw = raw }
        guard tracking, let previous = ink, !eraser.reviseStart else {
            lastDistance = 0
            velocity = .zero
            ink = raw
            preview = raw
            return
        }

        var filtered = raw
        if strength > 0 {
            // Follow steady motion without buffering frames. Trust the tip
            // more when it departs from the predicted direction or stops.
            let error = previous + velocity * dt - raw
            let deviation = error.length / (18 * strength)
            let weight = exp(-20 * dt / strength - deviation * deviation)
            let estimate = raw + error * min(weight, distance / max(0.001, error.length))
            if (estimate / Self.paper).onPage { filtered = estimate }

            if lastDistance > 0 {
                // Interpolate by distance along the stroke. This removes
                // lateral jitter without shifting a stop or a speed change.
                // Large bends get little correction so corners survive.
                let offset = (step * lastDistance - lastStep * distance) / (lastDistance + distance)
                let bend = offset.length / (15 * strength)
                var blend = min(0.65, strength) * exp(-bend * bend)
                // In small letters even a sharp reversal has a small
                // absolute offset. Keep it if both legs exceed rim noise.
                if band != nil, min(distance, lastDistance) > 4 {
                    let cosine = (step.x * lastStep.x + step.y * lastStep.y) / (distance * lastDistance)
                    blend *= min(1, max(0.2, cosine + 0.35))
                }
                refined = lastRaw + offset * blend
            }
        }
        lastStep = step
        lastDistance = distance
        let gain = 1 - exp(-dt * 20 / max(0.01, strength))
        velocity += (step / dt - velocity) * gain
        // Drop stale momentum immediately on a stop or reversal.
        if velocity.x * step.x + velocity.y * step.y <= 0 { velocity = .zero }
        let extensionVector = velocity * min(lead, dt) * min(1, distance / 6)
        let tip = filtered + extensionVector * min(1, 22 / max(0.01, extensionVector.length))
        ink = filtered
        preview = (tip / Self.paper).onPage ? tip : filtered
    }
}

/// The blue band moves with the rubber. Estimate the slowly changing
/// offset separately so that smoothing it doesn't delay the whole stroke.
private struct EraserMotion {
    private var offset: Point?
    private var previousBand = Point.zero
    private var previousTip = Point.zero
    private var firstShade: Double?
    private var smoothed = Point.zero
    private var speed = 0.0
    private(set) var reviseStart = false

    mutating func update(_ tip: Point, band: Point, shade: Double, dt: Double, strength: Double, start: Bool) -> Point {
        let measured = tip - band
        let travel = tip - previousTip
        let bandTravel = band - previousBand
        defer {
            previousBand = band
            previousTip = tip
        }
        reviseStart = false
        guard let offset else {
            self.offset = measured
            firstShade = start ? shade : nil
            smoothed = tip
            return tip
        }

        // The eraser shadow can touch before the rubber does. Revise only
        // the first point, and only when both landmarks move up together
        // as the shadow deepens. A tap still draws on its first frame.
        if let firstShade {
            self.firstShade = nil
            if firstShade < shade * 0.76, shade - firstShade > 0.1,
               travel.y < -6, bandTravel.y < -4, abs(travel.x) < -travel.y {
                reviseStart = true
                smoothed = tip
                self.offset = measured
                return tip
            }
        }

        let error = offset - measured
        // Tilting the shaft around a stationary tip moves the band
        // alone. In that case re-anchor immediately to the rubber.
        let tilt = bandTravel.length > 2 * travel.length + 2
        let weight = tilt || error.length > 16 ? 0 : exp(-dt * 5 / strength)
        self.offset = measured + error * weight
        var estimate = tip + error * weight
        if !(estimate / Motion.paper).onPage { estimate = tip }

        // One Euro style adaptive cutoff (Hz). Dampen slow wobble and
        // raise the cutoff immediately for larger writing movements.
        let rate = (estimate - smoothed).length / dt
        speed += (rate - speed) * (1 - exp(-dt * 15))
        let cutoff = 1.8 + 0.10 * speed
        // The regular motion filter already follows brisk strokes.
        // Fade out this extra pass by 250 paper units per second.
        let slow = max(0, 1 - rate / 250)
        let gain = 1 / (1 + slow * strength / (2 * .pi * cutoff * dt))
        smoothed += (estimate - smoothed) * gain
        return smoothed
    }
}
