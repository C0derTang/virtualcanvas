import Foundation

public struct LiveReading {
    public let reading: Reading
    /// First attached point when a new or fast-moving tip needed confirmation.
    public let initialPoints: [Point]
    public let shade: Double
}

/// Camera-only contact detection, shared by Desk View and video replay.
/// No capture buffers are retained between frames.
public final class LivePen {
    private var previous: AutomaticTip?
    private var lastBand: (time: Double, distance: Int)?
    private var lastPencil = -Double.infinity
    private var lastTime = -Double.infinity
    private var previousSize = Point.zero
    private var down = false
    private var contactShade = 0.0
    private var pending: Point?

    public init() {}

    public func track(_ frame: Frame, time: Double) -> LiveReading? {
        guard time.isFinite else { return nil }
        let dt = time-lastTime
        if dt <= 0 || dt > 0.095 || frame.size != previousSize {
            previous = nil
            lastPencil = -.infinity
            lastBand = nil
        }
        previousSize = frame.size
        lastTime = time
        // Avoid switching to a hand or the desk edge during a pencil flip.
        // A fast stroke can wash the blue band out for several frames.
        // Only an actual sighting can refresh its projected distance.
        if let band = lastBand, time-band.time > 0.30 { lastBand = nil }
        guard let tip = AutomaticTip.find(frame, near: previous, bandDistance: lastBand?.distance),
              tip.isPencil || time-lastPencil > 0.25 else {
            previous = nil
            lastBand = nil
            pending = nil
            down = false
            return nil
        }
        if let distance = tip.bandDistance { lastBand = (time,distance) }
        if !tip.isEraser { lastBand = nil }
        if tip.isPencil { lastPencil = time }
        let delta = previous.map { (tip.position-$0.position).length } ?? 1
        let speedLimit = down ? 2.5 : 1.0
        let continuous = previous?.kind == tip.kind && delta < min(0.10,0.022+speedLimit*dt)
        previous = tip

        // Require stronger contrast on touchdown than during a stroke.
        // A visible gap lifts immediately, including on a stationary pen.
        let start: Double, hold: Double
        if tip.isEraser {
            start = 0.26
            hold = max(0.14,contactShade*0.48)
        } else if tip.isPencil {
            start = 0.135
            hold = max(0.065,contactShade*0.40)
        } else {
            start = 0.31
            hold = max(0.12,contactShade*0.72)
        }
        let holding = down && continuous
        let attached = tip.shade >= (holding ? hold : start)
        var initial = [Point]()
        // An isolated dark frame during a fast sweep is often motion blur.
        // Confirm it on the next frame and restore its first point. A tracked
        // tip lowering in place still draws on the very first attached frame.
        let fastEntry = delta > max(0.01,0.65*dt)
        down = continuous && attached && (holding || !fastEntry || pending != nil)
        if down {
            if !holding, let pending { initial = [pending] }
            contactShade = holding ? contactShade*0.9 + tip.shade*0.1 : tip.shade
        }
        pending = attached && !down ? tip.position : nil
        let reading = Reading(position: tip.position, continuous: continuous,
                              contact: down ? 1 : 0, gap: nil)
        return LiveReading(reading: reading, initialPoints: initial, shade: tip.shade)
    }
}
