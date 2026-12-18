import Foundation

/// Borrowed BGRA pixels. Use only while the underlying buffer is locked.
public struct Frame {
    public let width: Int
    public let height: Int
    let stride: Int
    let bytes: UnsafePointer<UInt8>

    public init(width: Int, height: Int, stride: Int, bytes: UnsafePointer<UInt8>) {
        precondition(width > 0 && height > 0 && stride >= 4 * width)
        self.width = width
        self.height = height
        self.stride = stride
        self.bytes = bytes
    }

    var size: Point { Point(Double(width), Double(height)) }

    @inline(__always)
    func gray(_ x: Int, _ y: Int) -> Double {
        let p = bytes + (y &* stride &+ x &* 4)
        return (Double(p[0]) + 2 * Double(p[1]) + Double(p[2])) * 0.25
    }
}

/// A small, owned grayscale crop centered on the clicked nib, in sensor pixels.
public struct TipSample {
    let size: Point
    let center: Point
    let radius: Int
    let background: Double
    private let values: [Double]
    private let extent: Int
    private let contrast: Double

    public init?(_ frame: Frame, at point: Point) {
        let r = min(36, max(15, frame.width / 60))
        guard point.onPage else { return nil }
        let x = Int(point.x * Double(frame.width)), y = Int(point.y * Double(frame.height))
        guard x >= r, y >= r, x+r < frame.width, y+r < frame.height else { return nil }
        // Keep a border for aligning approximate clicks without retaining the frame.
        let extra = min(12, r/2)
        let limit = r + extra
        var pixels = [Double](), sorted = [Double]()
        for j in -limit...limit {
            for i in -limit...limit {
                let gray = frame.gray(min(frame.width-1, max(0, x+i)), min(frame.height-1, max(0, y+j)))
                pixels.append(gray)
                if abs(i) <= r && abs(j) <= r { sorted.append(gray) }
            }
        }
        sorted.sort()
        let low = sorted[sorted.count/20], high = sorted[sorted.count*19/20]
        let median = sorted[sorted.count/2]
        guard high-low >= 32 else { return nil }
        // A broad cast shadow can cover the median. Estimate exposed desk
        // from the bright tail, unless the pen is bright on a dark desk.
        let lightPen = median-low < (high-median)*0.45
        let bg = sorted[sorted.count * (lightPen ? 1 : 9)/10]
        contrast = max(bg-low, high-bg)
        extent = limit
        size = frame.size
        center = Point(Double(x), Double(y))
        radius = r
        background = bg
        values = pixels
    }

    func value(_ x: Int, _ y: Int) -> Double {
        values[(y+extent)*(extent*2+1) + x+extent] - background
    }

    // Clip out the moving shadow before comparing the two silhouettes.
    // Scaling each photo separately tolerates changes in camera exposure.
    private func silhouette(_ value: Double) -> Double {
        let weight = min(1, max(0, (abs(value)/contrast - 0.55)*3))
        return value < 0 ? -weight : weight
    }

    fileprivate func alignment(with other: TipSample) -> (Int, Int)? {
        let r = radius - 4, reach = extent - radius
        let a = values.map { silhouette($0-background) }
        let b = other.values.map { other.silhouette($0-other.background) }
        let row = 2*extent+1
        var indices = [Int]()
        let step = max(1, r/12)
        for y in stride(from: -r, through: r, by: step) {
            for x in stride(from: -r, through: r, by: step) where x*x+y*y <= r*r {
                indices.append((y+extent)*row + x+extent)
            }
        }
        var best = 0.5, shift: (Int, Int)?
        for dy in -reach...reach {
            for dx in -reach...reach {
                var overlap = 0.0, energy = 0.0
                let offset = dy*row + dx
                for i in indices {
                    let u = a[i], v = b[i+offset]
                    overlap += u*v
                    energy += u*u + v*v
                }
                guard energy > 0 else { continue }
                let score = 2*overlap/energy - 0.0003*Double(dx*dx + dy*dy)
                if score > best { best = score; shift = (dx,dy) }
            }
        }
        return shift
    }
}

public enum CalibrationError: LocalizedError {
    case resolutionChanged, noMatch, noShadow

    public var errorDescription: String? {
        switch self {
        case .resolutionChanged: return "Camera resolution changed. Retake both photos."
        case .noMatch: return "Mark the raised tip or retake the lifted photo."
        case .noShadow: return "Can’t see the shadow join and separate from the nib. Move a lamp lower and to one side, then capture both poses again."
        }
    }
}

private struct Pixel {
    let x, y: Int
    let value: Double
    func rotated(_ radians: Double) -> Pixel {
        let c = cos(radians), s = sin(radians)
        return Pixel(x: Int((Double(x)*c - Double(y)*s).rounded()),
                     y: Int((Double(x)*s + Double(y)*c).rounded()), value: value)
    }
}

private struct Pattern {
    let pixels: [Pixel]
    let energy: Double
    let count: Double

    init(_ raw: [Pixel]) {
        count = Double(raw.count)
        let mean = raw.reduce(0) { $0 + $1.value } / Double(raw.count)
        pixels = raw.map { Pixel(x: $0.x, y: $0.y, value: $0.value - mean) }
        energy = pixels.reduce(0) { $0 + $1.value * $1.value }
    }

    /// Zero-mean normalized correlation rejects exposure changes and flat areas.
    @inline(__always)
    func correlation(_ frame: Frame, _ x: Int, _ y: Int) -> Double {
        var sum = 0.0, squares = 0.0, dot = 0.0
        for p in pixels {
            let gray = frame.gray(x &+ p.x, y &+ p.y)
            sum += gray
            squares += gray * gray
            dot += gray * p.value
        }
        let variance = squares - sum * sum / count
        guard variance > energy * 0.14, variance < energy * 4 else { return -1 }
        return dot / sqrt(energy * variance)
    }
}

private struct Pose {
    let tip: Pattern
    let desk: [Pixel]
    let shadow: ShadowTest

    func contact(_ frame: Frame, _ x: Int, _ y: Int) -> (score: Double, gap: ShadowGap?) {
        let light = desk.map { frame.gray(x+$0.x, y+$0.y) }.sorted()
        return shadow.measure(frame, x: x, y: y, base: light[light.count*9/10])
    }
}

public struct PenProfile {
    fileprivate let size: Point
    fileprivate let start: Point
    fileprivate let margin: Int
    fileprivate let coarse: Pattern
    fileprivate let poses: [Pose]
    fileprivate let body: [Pixel]
    fileprivate let desk: [Pixel]
    fileprivate let polarity: Double

    public init(touching down: TipSample, lifted up: TipSample) throws {
        guard down.size == up.size else { throw CalibrationError.resolutionChanged }
        guard let shift = down.alignment(with: up) else { throw CalibrationError.noMatch }
        size = down.size
        start = up.center + Point(Double(shift.0), Double(shift.1))
        let r = down.radius - 4
        margin = down.radius
        var common = [Pixel](), shades = [Double]()
        var field = [Pixel](), sampled = [Pixel](), sparse = [Pixel]()
        let fine = max(1, r/11), rough = max(2, r/4)
        for y in -r...r {
            for x in -r...r where x*x + y*y <= r*r {
                let a = down.value(x,y), b = up.value(x+shift.0,y+shift.1)
                let pixel = Pixel(x: x, y: y, value: (a+b)*0.5)
                if x % fine == 0 && y % fine == 0 { sampled.append(pixel) }
                if x % rough == 0 && y % rough == 0 { sparse.append(pixel) }
                if abs(a) < 22 && abs(b) < 22 && x*x+y*y > r*r/3 { field.append(pixel) }
                if a*b > 0 && min(abs(a),abs(b)) > 35 { common.append(pixel) }

                // Do not interpret a shifted pen edge as a shadow. Require several
                // neighboring pixels to become darker *outside* the lifted nib.
                guard x*x+y*y <= r*r*2/3, b-a >= 13, a > -105, abs(b) <= 32 else { continue }
                var support = 0
                for j in -1...1 {
                    for i in -1...1 {
                        let d = down.value(x+i,y+j), u = up.value(x+i+shift.0,y+j+shift.1)
                        if u-d > 9 && abs(u) < 40 && d > -115 { support += 1 }
                    }
                }
                if support >= 5 {
                    shades.append(-a)
                }
            }
        }
        guard common.count >= 12, field.count >= 16 else {
            throw CalibrationError.noMatch
        }
        guard shades.count >= max(7, r/2) else { throw CalibrationError.noShadow }
        let sign = common.reduce(0) { $0 + $1.value } < 0 ? -1.0 : 1.0
        let shaft = common.filter { $0.value * sign > 0 }
        guard shaft.count >= 8, shaft.contains(where: { $0.x*$0.x + $0.y*$0.y < r*r/4 }) else {
            throw CalibrationError.noMatch
        }
        func spread(_ pixels: [Pixel], _ n: Int) -> [Pixel] {
            (0..<n).map { pixels[($0*2+1)*pixels.count/(n*2)] }
        }
        polarity = sign
        body = spread(shaft, 5)
        desk = spread(field, 5)
        coarse = Pattern(sparse + spread(shaft, 5))
        // Sample all around dark tips so a small rotation cannot put every
        // reference pixel in the moving shadow. Avoid bright shafts on dark desks.
        let background = sign < 0 ? (0..<40).map { index in
            let angle = Double(index) * .pi / 20
            let distance = Double(down.radius - 1)
            return Pixel(x: Int((distance * cos(angle)).rounded()),
                         y: Int((distance * sin(angle)).rounded()), value: 0)
        } : spread(field, 25)
        let strengths = shaft.map { abs($0.value) }.sorted()
        let shadow = try ShadowTest(down: down, up: up, shift: shift, radius: r,
                                    polarity: sign, ink: strengths[strengths.count*3/4],
                                    shade: shades.sorted()[shades.count/2])
        poses = [-18.0, -9, 0, 9, 18].map { degrees in
            let angle = degrees * .pi / 180
            return Pose(tip: Pattern(sampled.map { $0.rotated(angle) }),
                        desk: background.map { $0.rotated(angle) },
                        shadow: shadow.rotated(angle))
        }
    }
}

public struct Reading {
    public let position: Point
    public let continuous: Bool
    public let contact: Double
    public let gap: ShadowGap?
}

public final class Tracker {
    private var last: Point?
    private var velocity = Point.zero
    private var lastTime = 0.0

    public init() {}

    public func reset() {
        last = nil
        velocity = .zero
    }

    public func track(_ frame: Frame, profile: PenProfile, time: Double) -> Reading? {
        guard frame.size == profile.size, time.isFinite else { reset(); return nil }
        let dt = time - lastTime
        if dt <= 0 || dt > 0.095 { reset() }
        let predicted = (last ?? profile.start) + velocity * min(max(0, dt), 0.045)
        let radius = max(64, frame.width / 11)
        let local = find(frame, profile, near: predicted, radius: radius)
        guard let match = local ?? find(frame, profile, near: predicted, radius: nil) else {
            reset()
            return nil
        }
        let delta = match.point - (last ?? match.point)
        let continuous = last != nil && local != nil && (delta / frame.size).length < min(0.18, 0.032 + 3.6*dt)
        velocity = continuous ? velocity * 0.28 + delta * (0.72/dt) : .zero
        last = match.point
        lastTime = time
        return Reading(position: (match.point + Point(repeating: 0.5)) / frame.size,
                       continuous: continuous, contact: match.contact, gap: match.gap)
    }

    private func find(_ frame: Frame, _ profile: PenProfile, near target: Point, radius: Int?)
        -> (point: Point, contact: Double, gap: ShadowGap?)? {
        let m = profile.margin
        let left = radius.map { max(m, Int(target.x)-$0) } ?? m
        let right = radius.map { min(frame.width-m, Int(target.x)+$0) } ?? frame.width-m
        let top = radius.map { max(m, Int(target.y)-$0) } ?? m
        let bottom = radius.map { min(frame.height-m, Int(target.y)+$0) } ?? frame.height-m
        guard left < right, top < bottom else { return nil }
        let step = max(2, m/8)
        var seeds: [(x: Int, y: Int, score: Double)] = []
        // A cheap signed contrast test discards flat desk pixels before correlation.
        for y in stride(from: top, to: bottom, by: step) {
            for x in stride(from: left, to: right, by: step) {
                var delta = 0.0
                for p in profile.body { delta += frame.gray(x &+ p.x,y &+ p.y) }
                for p in profile.desk { delta -= frame.gray(x &+ p.x,y &+ p.y) }
                guard delta * profile.polarity > 65 else { continue }
                let similarity = profile.coarse.correlation(frame, x, y)
                guard similarity > 0.46 else { continue }
                let distance = hypot(Double(x)-target.x, Double(y)-target.y)
                let score = similarity - min(0.12, distance / Double(frame.width) * 0.7)
                if seeds.count == 5 && score <= seeds[4].score { continue }
                seeds.append((x,y,score))
                seeds.sort { $0.score > $1.score }
                if seeds.count > 5 { seeds.removeLast() }
            }
        }

        var winner: (x: Int, y: Int, pose: Pose)?
        var best = 0.72
        for seed in seeds {
            for pose in profile.poses {
                for y in max(m,seed.y-step)...min(frame.height-m-1,seed.y+step) {
                    for x in max(m,seed.x-step)...min(frame.width-m-1,seed.x+step) {
                        let similarity = pose.tip.correlation(frame, x, y)
                        if similarity > best {
                            best = similarity
                            winner = (x, y, pose)
                        }
                    }
                }
            }
        }
        guard let winner else { return nil }
        let x = winner.x, y = winner.y, pose = winner.pose
        func offset(_ dx: Int, _ dy: Int) -> Double {
            let before = pose.tip.correlation(frame, x-dx, y-dy)
            let after = pose.tip.correlation(frame, x+dx, y+dy)
            let curvature = 2*best - before - after
            guard curvature > 0.001 else { return 0 }
            return max(-0.5, min(0.5, 0.5*(after-before)/curvature))
        }
        let location = Point(Double(x)+offset(1,0), Double(y)+offset(0,1))
        let contact = pose.contact(frame, x, y)
        return (location, contact.score, contact.gap)
    }
}

extension TipSample {
    /// The hand only moves a little during the guided lift. Match the nib's
    /// high-contrast structure first, then refine its location at pixel resolution.
    public func locate(in frame: Frame) -> Point? {
        guard size == frame.size else { return nil }
        func pattern(spacing: Int) -> Pattern {
            var pixels = [Pixel]()
            for y in stride(from: -radius, through: radius, by: spacing) {
                for x in stride(from: -radius, through: radius, by: spacing) where x*x+y*y < radius*radius {
                    pixels.append(Pixel(x: x, y: y, value: contrast * silhouette(value(x, y))))
                }
            }
            return Pattern(pixels)
        }
        let step = max(2, radius/9)
        let rough = pattern(spacing: max(2,radius/5))
        let reach = max(44, min(160, frame.width/10))
        var best = -1.0, bx = Int(center.x), by = Int(center.y)
        let cx = bx, cy = by
        for y in stride(from: max(radius,cy-reach), through: min(frame.height-radius-1,cy+reach), by: step) {
            for x in stride(from: max(radius,cx-reach), through: min(frame.width-radius-1,cx+reach), by: step) {
                let score = rough.correlation(frame, x, y) - hypot(Double(x-cx),Double(y-cy))*0.08/Double(reach)
                if score > best { best = score; bx = x; by = y }
            }
        }
        guard best >= 0.48 else { return nil }
        let fine = pattern(spacing: max(1,radius/15))
        let seedX = bx, seedY = by
        best = -1
        for y in max(radius,seedY-step-1)...min(frame.height-radius-1,seedY+step+1) {
            for x in max(radius,seedX-step-1)...min(frame.width-radius-1,seedX+step+1) {
                let score = fine.correlation(frame, x, y)
                if score > best { best = score; bx = x; by = y }
            }
        }
        guard best >= 0.73 else { return nil }
        return Point(Double(bx)+0.5,Double(by)+0.5) / size
    }
}

extension Reading {
    /// A slightly lower lift threshold suppresses chatter within a stroke.
    public func isTouching(previouslyDown: Bool, threshold: Double) -> Bool {
        contact >= (previouslyDown && continuous ? threshold - 0.14 : threshold)
    }
}
