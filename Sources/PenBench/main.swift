import Foundation
import PenCore

let w = 1920, h = 1440
var pixels = [UInt8](repeating: 205, count: w*h*4)
let tracker = Tracker()
var times = [Double](), errors = [Double](), reacquire = [Double]()
var previous: Point?

func withFrame<T>(_ body: (Frame) -> T) -> T {
    pixels.withUnsafeBufferPointer { buffer in
        body(Frame(width: w, height: h, stride: w*4, bytes: buffer.baseAddress!))
    }
}

// Grayscale cone, shaft and a short, soft-edged shadow that separates on lift.
func paint(_ p: Point, shadowOffset: Double, shade: Double, angle: Double) {
    if let prev = previous {
        for y in Int(prev.y)-60...Int(prev.y)+60 {
            for x in Int(prev.x)-60...Int(prev.x)+60 {
                let i = 4*(y*w+x)
                pixels[i] = 205
                pixels[i+1] = 205
                pixels[i+2] = 205
            }
        }
    }
    previous = p
    let c = cos(angle), s = sin(angle)
    for y in Int(p.y)-60...Int(p.y)+60 {
        for x in Int(p.x)-60...Int(p.x)+60 {
            let dx = Double(x)+0.5-p.x, dy = Double(y)+0.5-p.y
            let u = dx*c + dy*s, v = dx*s - dy*c
            let shadow = max(0, min(1, (4 + 0.16*v - abs(u-shadowOffset-0.72*v)) / 2))
            let pen = max(0, min(1, 1.3 + min(10, v*0.33) - abs(u)))
            let level = 205 - shade * shadow * min(1, max(0, (v+3)/4))
            let value = UInt8(level - (level - 40)*pen*min(1,max(0,v+0.7)))
            let i = 4*(y*w+x)
            pixels[i] = value
            pixels[i+1] = value
            pixels[i+2] = value
        }
    }
}
func sample(_ down: Bool) -> TipSample {
    paint(Point(960.5,720.5), shadowOffset: down ? 0 : 26, shade: 52, angle: 0)
    return withFrame { TipSample($0, at: Point(0.5,0.5))! }
}
let profile = try PenProfile(touching: sample(true), lifted: sample(false))
var missed = 0, falseInk = 0, skipped = 0
for i in 0..<660 {
    let t = Double(i) / 30
    let p = Point(960 + 420 * sin(2*t), 720 + 245 * cos(3*t))
    let down = i % 30 < 18
    // Sweep intensity independently of height. Include close hovers and a
    // cast shadow that still overlaps part of the original contact patch.
    let offset = down ? 0.0 : [9.0, 14.0, 26.0][(i/30)%3]
    paint(p, shadowOffset: offset, shade: 52 + 20*cos(3.2*t), angle: 0.16*sin(t))
    withFrame { frame in
        if i % 10 == 0 { tracker.reset() }
        let start = DispatchTime.now().uptimeNanoseconds
        let result = tracker.track(frame, profile: profile, time: t)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        guard i >= 60 else { return }
        if i % 10 == 0 { reacquire.append(ms) } else { times.append(ms) }
        guard let result else { missed += 1; return }
        if !down && result.contact >= 0.65 { falseInk += 1 }
        if down && result.contact < 0.65 { skipped += 1 }
        errors.append((result.position * Point(Double(w), Double(h)) - p).length)
    }
}
func report(_ values: [Double], _ label: String) {
    let data = values.sorted()
    guard !data.isEmpty else { print(label, "no samples"); return }
    print(label, String(format: "n=%d median %.3f  p95 %.3f  max %.3f",
                        data.count, data[data.count/2], data[data.count*95/100], data.last!))
}
print("Synthetic grayscale nib and shadow at 1920 x 1440. Detector only.")
report(times, "Tracking (ms)")
report(reacquire, "Reacquisition (ms)")
report(errors, "Tip error (px)")
print("Lost \(missed)/600, false touches \(falseInk), missed touches \(skipped) among tracked frames at threshold 0.65")
