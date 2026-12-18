import Vision
import PenCore

/// Fingertips in normalized top-left camera coordinates. Use pixel distances
/// for the pose tests so that changing camera aspect ratio doesn't change them.
struct HandPose {
    let index: Point
    let thumb: Point?

    init(index: Point, thumb: Point? = nil) {
        self.index = index
        self.thumb = thumb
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

    init() { request.maximumHandCount = 2 }

    func submit(_ buffer: CVPixelBuffer, completion: @escaping ([HandPose]) -> Void) {
        guard available.wait(timeout: .now()) == .success else { return }
        worker.async { [self] in
            defer { available.signal() }
            let poses = autoreleasepool { detect(buffer) }
            DispatchQueue.main.async { completion(poses) }
        }
    }

    private func detect(_ buffer: CVPixelBuffer) -> [HandPose] {
        let size = Point(Double(CVPixelBufferGetWidth(buffer)), Double(CVPixelBufferGetHeight(buffer)))
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let points = try? observation.recognizedPoints(.all) else { return nil }
            let joints = points.compactMapValues { point -> Point? in
                guard point.confidence >= 0.3 else { return nil }
                return Point(point.location.x, 1 - point.location.y) * size
            }
            return HandPose.recognize(joints, size: size)
        }
    }
}

struct HandNavigation {
    enum Mode { case pan, zoom }
    private struct Sample {
        let index: Point
        let thumb: Point?
        let time: Double
        var mode: Mode { thumb == nil ? .pan : .zoom }
        var span: Double { max(24, ((thumb ?? index) - index).length) }
    }

    private var previous: Sample?
    private var anchor = Point.zero
    private var span = 0.0
    private(set) var mode: Mode?
    private(set) var pointer: Point?

    mutating func update(_ poses: [HandPose], at time: Double, map: DeskMap, view: Viewport) -> Viewport {
        let samples = poses.compactMap { pose -> Sample? in
            guard let index = map.project(pose.index) else { return nil }
            let thumb = pose.thumb.flatMap(map.project)
            guard pose.thumb == nil || thumb != nil else { return nil }
            return Sample(index: index * Motion.paper, thumb: thumb.map { $0 * Motion.paper }, time: time)
        }
        let last = previous
        let target = last?.index ?? Viewport.center
        guard let sample = samples.min(by: { ($0.index-target).length < ($1.index-target).length }) else {
            self = HandNavigation()
            return view
        }
        previous = sample
        // Confirm each new gesture twice. Re-anchor after a hand switch,
        // skipped detections or mode changes so no old delta can leak through.
        guard let last, time > last.time, time - last.time < 0.14,
              sample.mode == last.mode, (sample.index - last.index).length < 165 else {
            mode = nil
            pointer = nil
            return view
        }
        if mode == nil {
            anchor = last.thumb.map { ($0 + last.index) / 2 } ?? last.index
            span = last.span
            mode = sample.mode
            pointer = anchor
        }
        switch sample.mode {
        case .pan:
            let delta = sample.index - anchor
            guard delta.length > 3 else { return view }
            let movement = delta * min(0.92, 0.36 + delta.length / 65)
            anchor += movement
            pointer = anchor
            return view.panned(by: movement)
        case .zoom:
            // Keep the original midpoint fixed, even if the hand drifts.
            guard abs(sample.span - span) > max(3, span * 0.03) else { return view }
            let next = span + 0.65 * (sample.span - span)
            defer { span = next }
            return view.zoomed(by: next / span, at: anchor)
        }
    }
}
