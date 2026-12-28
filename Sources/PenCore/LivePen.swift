import Foundation

public struct LiveReading {
    public let reading: Reading
    /// First attached point when a new or fast-moving tip needed confirmation.
    public let initialPoints: [Point]
    public let shade: Double
    public internal(set) var band: Point?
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
    private var shadow = EraserShadow()

    public init() {}

    public func track(_ frame: Frame, time: Double) -> LiveReading? {
        guard time.isFinite else { return nil }
        let dt = time-lastTime
        if dt <= 0 || dt > 0.095 || frame.size != previousSize {
            previous = nil
            lastPencil = -.infinity
            lastBand = nil
            shadow = EraserShadow()
            pending = nil
            down = false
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
        defer { previous = tip }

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
        // Once contact is established, retain the near-shadow test through
        // short motion blur. A visible gap still releases immediately.
        var attached = holding ? tip.shade >= hold : tip.surfaceShadow && tip.shade >= start
        if tip.band == nil {
            shadow = EraserShadow()
        } else if attached {
            attached = shadow.accepts(tip, previous: previous, time: time, holding: holding,
                                      delta: delta, contactShade: contactShade)
        }
        var initial = [Point]()
        // An isolated dark frame during a fast sweep is often motion blur.
        // Confirm it on the next frame and restore its first point. A tracked
        // tip lowering in place still draws on the very first attached frame.
        let fastEntry = delta > max(0.01,0.65*dt)
        down = continuous && attached && (holding || !fastEntry || pending != nil)
        if down {
            if !holding, let pending { initial = [pending] }
            contactShade = holding ? contactShade*0.9 + tip.shade*0.1 : tip.shade
            if tip.band != nil { shadow.observe(tip, time: time) }
        }
        pending = attached && !down ? tip.position : nil
        let reading = Reading(position: tip.position, continuous: continuous,
                              contact: down ? 1 : 0, gap: nil)
        return LiveReading(reading: reading, initialPoints: initial, shade: tip.shade, band: tip.band)
    }
}

/// Short-term contrast reference for a banded eraser. Keep it across
/// letters, but relearn the light when starting in a new part of the desk.
private struct EraserShadow {
    private var lastTouch = -Double.infinity
    private var lastPoint = Point.zero
    private var rim = 0.0
    private var side = 0.0

    mutating func accepts(_ tip: AutomaticTip, previous: AutomaticTip?, time: Double,
                          holding: Bool, delta: Double, contactShade: Double) -> Bool {
        let since = time - lastTouch
        let distance = (tip.position - lastPoint).length
        if since > 2 || (since > 0.25 && distance > 0.16 && delta > 0.01) {
            self = EraserShadow()
            return true
        }
        // In soft light the rim and desk are too similar to distinguish
        // motion blur from a lift. Keep the normal gap test in that case.
        guard rim >= 0.45, side >= 0.38 else { return true }

        // A light dot can follow a nearby stroke. Require a new rise
        // in contrast after a clear lift, with very little motion.
        if !holding, since > 0.075, since < 0.25, delta < 0.007, distance < 0.045,
           tip.shade >= 0.30, let previous, tip.shade > previous.shade + 0.05 {
            return true
        }

        guard tip.shade >= min(0.42, rim * (holding ? 0.72 : 0.82)) else { return false }
        // When both signals fade together release before drawing a tail.
        if holding, !tip.surfaceShadow, tip.shade >= rim * 0.9 { return true }
        let fading = holding && tip.sideShade < (previous?.sideShade ?? 0) * 0.8 &&
            tip.shade < contactShade * 0.90
        return tip.sideShade >= min(0.41, side * (fading ? 0.82 : 0.72))
    }

    mutating func observe(_ tip: AutomaticTip, time: Double) {
        let gain = rim == 0 ? 1 : 0.15
        rim += gain * (tip.shade - rim)
        side += gain * (tip.sideShade - side)
        lastPoint = tip.position
        lastTouch = time
    }
}
