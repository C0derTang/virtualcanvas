import Vision
import PenCore

/// Fingertips in normalized top-left camera coordinates. Use pixel distances
/// for the pose tests so that changing camera aspect ratio doesn't change them.
struct HandPose {
    let index: Point
    let thumb: Point?
    let outline: Bool
    let tucked: Bool
    var touching: Bool

    init(index: Point, thumb: Point? = nil, outline: Bool = false, tucked: Bool = false, touching: Bool = true) {
        self.index = index
        self.thumb = thumb
        self.outline = outline
        self.tucked = tucked
        self.touching = touching
    }

    typealias Joint = VNHumanHandPoseObservation.JointName

    static func recognize(_ joints: [Joint: Point], size: Point) -> Self? {
        guard let index = joints[.indexTip], let base = joints[.indexMCP],
              let pip = joints[.indexPIP] else { return nil }
        let axis = index - base
        let length = axis.length
        let reach = (index - pip).length + (pip - base).length
        guard length > 0.055 * min(size.x, size.y), length > 0.86 * reach else { return nil }

        // A pointing index must project beyond the other fingertips. This
        // excludes a flat hand and most writing grips, even with a cropped wrist.
        func along(_ v: Point) -> Double { (v.x * axis.x + v.y * axis.y) / (length * length) }
        let others: [Joint] = [.middleTip, .ringTip, .littleTip]
        let tips = others.compactMap { joints[$0] }
        guard !tips.isEmpty, tips.allSatisfy({ along($0 - base) < 0.65 }) else { return nil }

        // A thumb tucked across the palm is a pan. A thumb reaching out
        // sideways or up toward the index fingertip is a pinch/spread.
        if let thumb = joints[.thumbTip], let root = joints[.thumbMP] {
            let v = thumb - base
            let lateral = (axis.x * v.y - axis.y * v.x) / (length * length)
            let palm = joints[.littleMCP] ?? joints[.ringMCP] ?? joints[.middleMCP]
            let outside = palm.map { p in
                let side = p - base
                return lateral * (axis.x * side.y - axis.y * side.x) < 0
            } ?? true
            if (thumb - root).length > 0.25 * length,
               (outside && abs(lateral) > 0.31) || along(v) > 0.36 {
                return HandPose(index: index/size, thumb: thumb/size)
            }
        }
        return HandPose(index: index/size)
    }
}

/// One request in flight, no queue of retained camera buffers. Neither
/// inference nor waiting for a busy worker runs on the pen tracking path.
final class HandDetector {
    private let worker = DispatchQueue(label: "studio.hands", qos: .userInitiated)
    private let available = DispatchSemaphore(value: 1)
    private let request = VNDetectHumanHandPoseRequest()
    private var fingers = FingerTracker()

    init() { request.maximumHandCount = 2 }

    func submit(_ buffer: CVPixelBuffer, pen: Point?, time: Double, completion: @escaping ([HandPose]) -> Void) {
        guard available.wait(timeout: .now()) == .success else { return }
        worker.async { [self] in
            defer { available.signal() }
            let poses = autoreleasepool { detect(buffer, pen: pen, time: time) }
            DispatchQueue.main.async { completion(poses) }
        }
    }

    // The camera sends BGRA frames. Never hold the read lock during Vision.
    private func detect(_ buffer: CVPixelBuffer, pen: Point?, time: Double) -> [HandPose] {
        func readOutline() -> FingerOutline? {
            guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let pixels = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            return FingerOutline(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                 stride: CVPixelBufferGetBytesPerRow(buffer),
                                 pixels: pixels.assumingMemoryBound(to: UInt8.self))
        }
        guard let frame = readOutline() else { return [] }
        if let hand = fingers.track(pen: pen, time: time, outline: { frame }) { return [hand] }

        // Still allow a free hand to navigate without a pen in view.
        let size = Point(Double(CVPixelBufferGetWidth(buffer)), Double(CVPixelBufferGetHeight(buffer)))
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let points = try? observation.recognizedPoints(.all) else { return nil }
            let joints = points.compactMapValues { point -> Point? in
                guard point.confidence >= 0.3 else { return nil }
                return Point(point.location.x, 1 - point.location.y) * size
            }
            guard var hand = HandPose.recognize(joints, size: size) else { return nil }
            hand.touching = frame.touchesDesk(at: hand.index)
            return hand
        }
    }
}

struct HandNavigation {
    enum Mode { case pan, zoom }
    private struct Sample {
        let index: Point
        let thumb: Point?
        let time: Double
        let outline: Bool
        var mode: Mode
        var merged: Bool { outline && thumb == index }
        var midpoint: Point { (index + (thumb ?? index)) / 2 }
        static func outlineSpan(_ separation: Double) -> Double { max(140, separation) + 220 }
        var span: Double {
            let separation = ((thumb ?? index) - index).length
            // A contour gives a less precise span than two landmarks.
            // Soften the gain near a closed pinch to avoid huge jumps.
            return outline ? Self.outlineSpan(separation) : max(24, separation)
        }
    }

    private var previous: Sample?
    private var spreadStart: Sample?
    private var lastSweep = -Double.infinity
    private var lastPinch: Sample?
    private var closedPinch: Sample?
    private var pointOrigin: Point?
    private var anchor = Point.zero
    private var span = 0.0
    private(set) var mode: Mode?
    private(set) var pointer: Point?

    mutating func update(_ poses: [HandPose], at time: Double, map: DeskMap, view: Viewport,
                         layout: CanvasLayout = CanvasLayout(), panSensitivity: Double = 1,
                         zoomSensitivity: Double = 1) -> Viewport {
        func project(_ point: Point) -> Point? {
            map.project(point).flatMap(ToolStrip.canvas)
        }
        let samples = poses.compactMap { pose -> Sample? in
            guard pose.touching, let index = project(pose.index) else { return nil }
            var thumb: Point?
            if let tip = pose.thumb, let center = project((tip + pose.index) / 2) {
                // The thumb can reach beyond the drawing outline. Keep the
                // same gesture if its center is still inside the drawing area.
                thumb = project(tip) ?? (center * 2 - index)
            } else if pose.thumb != nil && !pose.tucked {
                return nil
            }
            let zooming = thumb != nil && !pose.tucked
            // Classify gestures in fixed page units. Opening the sidebar
            // changes the screen aspect ratio, not the motion on the desk.
            return Sample(index: index * Motion.paper, thumb: thumb.map { $0 * Motion.paper },
                          time: time, outline: pose.outline, mode: zooming ? .zoom : .pan)
        }
        let last = previous
        let target = last?.index ?? Viewport.center
        guard var sample = samples.min(by: { ($0.index-target).length < ($1.index-target).length }) else {
            // A merged fingertip can hide both landmarks for a few frames.
            if poses.isEmpty, mode == .zoom, let last, time > last.time, time-last.time < 0.11 { return view }
            self = HandNavigation()
            return view
        }
        // The visible edge of a tucked thumb jumps as the hand rotates
        // during a swipe. Compare against the start of the short motion
        // window so that slow drags also count as sideways travel.
        if mode != .zoom, let thumb = sample.thumb, sample.outline {
            if let start = spreadStart, let last, time > last.time,
               time - last.time < 0.14, time - start.time < 0.22 {
                if max(abs(sample.index.x - start.index.x), abs(sample.index.x - last.index.x)) > 24 {
                    lastSweep = time
                    spreadStart = sample
                } else if time - lastSweep > 0.16 {
                    // A deep contour can contract abruptly on landing.
                    // Look for the index moving toward it or two close tips.
                    let change = sample.span - start.span
                    let converging = sample.index.y - start.index.y > 14
                    let closing = change < -52 && (converging || sample.span < Sample.outlineSpan(225))
                    if change > 52 || closing { sample.mode = .zoom }
                }
            } else {
                spreadStart = sample
            }
            // Keep panning through a brief glimpse of the thumb under
            // the index. A sideways thumb or merged pinch can still take over.
            let axis = thumb - sample.index
            if mode == .pan, time - lastSweep <= 0.16, axis.y > 3 * abs(axis.x) {
                sample.mode = .pan
            }
        } else {
            spreadStart = nil
        }
        // A lifting index retreats down the frame. Its shadow can still
        // look attached for a few frames as the thumb opens in the air.
        // Keep the closed pivot during that retreat, but let a planted
        // index reverse direction immediately.
        if mode == .zoom, sample.outline, let closed = closedPinch,
           time > closed.time, time - closed.time < 0.20,
           sample.index.y - closed.index.y > 28, sample.span > span,
           sample.mode == .zoom, abs(sample.index.x - closed.index.x) < 45 {
            return view
        }
        previous = sample
        // A closed pinch can look like a lone index. Keep the same pivot
        // through a brief occlusion. Let a sustained point or a sweep
        // across the pinch axis start panning without waiting for a timer.
        if mode == .zoom, let pinch = lastPinch, let last,
           time > last.time, time-last.time < 0.14,
           time-pinch.time < (pinch.merged ? 0.42 : 0.28),
           (sample.index-last.index).length < 165, pinch.outline == sample.outline {
            if sample.mode == .zoom { return zoom(sample, view: view, sensitivity: zoomSensitivity) }
            if pointOrigin == nil || time-last.time > 0.06 || (last.thumb == nil) != (sample.thumb == nil) {
                pointOrigin = sample.index
            }
            let axis = (pinch.thumb ?? pinch.index) - pinch.index
            let travel = sample.index - (pointOrigin ?? sample.index)
            // A closed pair can move vertically as the hand lifts. When
            // the tips coincide, use the upright outline as the axis.
            let across = axis.length < 1 ? abs(travel.x)
                : abs(travel.x * axis.y - travel.y * axis.x) / axis.length
            if across < (pinch.outline ? 45 : 30) {
                // A vertical spread can look tucked at full extension.
                // Follow a continuous spread, but ignore a sudden jump
                // from the closed tips to the base of the grip.
                if sample.thumb == nil {
                    // The thumb can disappear behind the index at the
                    // end of a pinch. Only count motion toward its last
                    // visible position, bounded by the closed span.
                    guard pinch.outline, time-pinch.time < 0.12, let thumb = pinch.thumb,
                          !pinch.merged, axis.length < 270 else { return view }
                    let remaining = (thumb - sample.index).length
                    guard remaining < axis.length else { return view }
                    return applySpan(min(span, Sample.outlineSpan(remaining)), outline: true,
                                     view: view, sensitivity: zoomSensitivity)
                }
                guard sample.span < pinch.span * 1.35 else { return view }
                return zoom(sample, view: view, sensitivity: zoomSensitivity)
            }
        }
        // Confirm each new gesture twice. Re-anchor after a hand switch,
        // skipped detections or mode changes so no old delta can leak through.
        guard let last, time > last.time, time - last.time < 0.14,
              (sample.mode == .zoom ? last.thumb != nil : last.mode == .pan),
              sample.outline == last.outline, (sample.index - last.index).length < 165 else {
            mode = nil
            lastPinch = nil
            pointer = nil
            return view
        }
        if mode != sample.mode {
            lastPinch = nil
            closedPinch = nil
            let start = spreadStart.flatMap { $0.time < time ? $0 : nil } ?? last
            anchor = sample.mode == .zoom ? start.midpoint : last.index
            span = start.span
            mode = sample.mode
            pointer = layout.screen(anchor / Motion.paper)
            // At the start of a sideways drag both fingers may be visible.
            // Keep the original span until separation beats sideways drift.
            if sample.outline, sample.mode == .zoom,
               abs(sample.span - span) < abs(sample.index.x - start.index.x) {
                lastPinch = sample
                return view
            }
        }
        switch sample.mode {
        case .pan:
            let delta = sample.index - anchor
            guard delta.length > 3 else { return view }
            let movement = delta * min(0.92, 0.36 + delta.length / 65)
            anchor += movement
            pointer = layout.screen(anchor / Motion.paper)
            // Keep the pointer on the finger regardless of pan sensitivity.
            return view.panned(by: movement * (layout.size / Motion.paper) * panSensitivity)
        case .zoom:
            return zoom(sample, view: view, sensitivity: zoomSensitivity)
        }
    }

    private mutating func zoom(_ sample: Sample, view: Viewport, sensitivity: Double) -> Viewport {
        if sample.mode == .zoom { pointOrigin = nil }
        if sample.outline, sample.span == Sample.outlineSpan(0) {
            if sample.index.y <= (closedPinch?.index.y ?? .infinity) {
                closedPinch = sample
            }
        } else {
            closedPinch = nil
        }
        lastPinch = sample
        return applySpan(sample.span, outline: sample.outline, view: view, sensitivity: sensitivity)
    }

    private mutating func applySpan(_ measured: Double, outline: Bool, view: Viewport, sensitivity: Double) -> Viewport {
        // Keep the original midpoint fixed, even if the hand drifts.
        guard let pointer, abs(measured - span) > max(3, span * 0.03) else { return view }
        let weight = outline ? 0.75 : 0.65
        let next = span + weight * (measured - span)
        defer { span = next }
        return view.pinched(by: next / span, at: pointer, sensitivity: sensitivity)
    }
}
