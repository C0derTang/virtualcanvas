import Foundation

/// Find a narrow, downward-extending barrel. A coarse component search finds
/// candidates, then the apex is measured at the camera's native resolution.
struct AutomaticTip {
    let position: Point
    let shade: Double
    let surfaceShadow: Bool
    let kind: UInt8
    let bandDistance: Int?
    var band: Point?
    var sideShade = 0.0
    private static let yellow: UInt8 = 5
    private static let eraser: UInt8 = 6
    var isEraser: Bool { kind == Self.eraser }
    var isPencil: Bool { kind == Self.yellow || kind == Self.eraser }

    @inline(__always)
    static func isYellow(_ r: Int, _ g: Int, _ b: Int) -> Bool {
        r >= g && g-b > 29 && r-b > 65 && 3*(r-g) < 5*(g-b)
    }

    @inline(__always)
    private static func label(_ frame: Frame, _ x: Int, _ y: Int) -> UInt8 {
        let p = frame.bytes + (y &* frame.stride &+ x &* 4)
        let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
        if isYellow(r,g,b) { return yellow }
        if r-g > 66 && r-b > 51 && 2*g < r+35 { return 1 }
        if b-r > 42 && b-g > 24 { return 2 }
        if g-r > 32 && g-b > 19 { return 3 }
        if max(r,g,b) < 89 && max(r,g,b)-min(r,g,b) < 40 { return 4 }
        return 0
    }

    static func find(_ frame: Frame, near previous: AutomaticTip?, bandDistance: Int?) -> AutomaticTip? {
        let w = frame.width, h = frame.height
        guard w >= 160, h >= 120 else { return nil }
        if let cap = Eraser.find(in: frame, previousDistance: bandDistance, near: previous?.position),
           var tip = measure(frame, Double(cap.x), cap.y, eraser, cap.bandDistance) {
            tip.band = Point(Double(cap.bandX), Double(cap.y + cap.bandDistance)) / frame.size
            return tip
        }
        let step = max(1, w/480)
        let pad = max(8, w/20)
        let center = previous.map { $0.position * frame.size } ?? frame.size/2
        // Scan the whole desk on each frame. A cropped search can mistake
        // a finger for the tip during a fast move to the next line.
        let left = pad, right = w-pad, top = pad, bottom = min(h-pad,h*87/100)
        guard right > left, bottom > top else { return nil }
        // A blank one-cell border permits flood filling without row wrap.
        let cols = (right-left)/step + 2, rows = (bottom-top)/step + 2
        var grid = [UInt8](repeating: 0, count: cols*rows)
        for j in 1..<(rows-1) {
            let y = top+(j-1)*step
            for i in 1..<(cols-1) {
                grid[j*cols+i] = label(frame, left+(i-1)*step, y)
            }
        }
        var component = [Int]()
        let neighbors = [-1,1,-cols,cols]
        var best = 0.0, winner: AutomaticTip?
        for seed in grid.indices where grid[seed] != 0 {
            let kind = grid[seed]
            grid[seed] = 0
            component.removeAll(keepingCapacity: true)
            component.append(seed)
            var cursor = 0, end = seed
            while cursor < component.count {
                let node = component[cursor]
                end = max(node,end)
                cursor += 1
                for offset in neighbors where grid[node+offset] == kind {
                    grid[node+offset] = 0
                    component.append(node+offset)
                }
            }
            let height = (end/cols - seed/cols + 1)*step
            let area = component.count * step * step
            guard height >= w/40, area >= w*w/18000, area/height < w/10 else { continue }
            let x = left + (seed%cols-1)*step, y = top + (seed/cols-1)*step
            guard x > left, x < right-step, y > top else { continue }
            if kind == yellow {
                guard let axis = PencilAxis(component: component, columns: cols, origin: pad,
                                            step: step, frameWidth: w),
                      axis.hasExposedSides(in: frame),
                      let point = axis.endpoint(in: frame, previousDistance: bandDistance),
                      let tip = measure(frame, Double(point.x), point.y, point.flat ? eraser : yellow, point.distance) else { continue }
                let score = 7 + min(2, Double(height)/Double(axis.width)*0.5)
                    - Double(point.y)/Double(h)
                if score > best { winner = tip; best = score }
                continue
            }

            let distance = (Point(Double(x),Double(y))-center).length
            let proximity = previous == nil ? 0 : max(0,1-distance/Double(w/6))
            let size = min(2, Double(area)*3000/Double(w*w)) + min(1,Double(height)*11/Double(w))
            let score = size + 0.5*proximity - Double(y)/Double(h) +
                        (kind == previous?.kind ? 0.55 : 0) + (kind == 4 ? 0 : 2)
            guard score > best, let tip = refine(frame, x, y, kind, step) else { continue }
            winner = tip
            best = score
        }
        return winner
    }

    private static func refine(_ f: Frame, _ x: Int, _ y: Int, _ kind: UInt8, _ step: Int) -> AutomaticTip? {
        let span = max(5, f.width/72)
        var top: Int?, total = 0, count = 0
        for row in (y-2*step)...(y+2*step) {
            var sum = 0, n = 0
            for col in (x-span)...(x+span) where label(f,col,row) == kind {
                sum += col
                n += 1
            }
            if n < max(2,step) { continue }
            if top == nil { top = row }
            total += sum; count += n
            if row >= top!+step { break }
        }
        guard let ty = top, count > 0 else { return nil }
        return measure(f, Double(total)/Double(count), ty, kind)
    }

    // The red edge of a fingertip can sit off-center on a tilted hand.
    // Look across its full width, including darker skin in the shadow,
    // while preserving the higher pigment contrast of a red barrel.
    private static func resemblesFinger(_ f: Frame, x: Int, y: Int) -> Bool {
        let step = max(1, f.width / 320)
        guard x >= 14 * step, x + 14 * step < f.width, y + 20 * step < f.height else { return false }
        var broadRows = 0, pigment = 0
        for depth in stride(from: 8, through: 20, by: 3) {
            let row = f.bytes + (y + depth * step) * f.stride
            var count = 0
            for dx in -14...14 {
                let p = row + (x + dx * step) * 4
                let r = Int(p[2]), g = Int(p[1]), b = Int(p[0])
                if r-g > 115, r-b > 105 { pigment += 1 }
                if r-g > 22, r-b > 20, 3*(r-g) > 5*(g-b), 2*r < 7*g { count += 1 }
            }
            if count >= 15 { broadRows += 1 }
        }
        return broadRows >= 4 && pigment < 15
    }

    private static func measure(_ f: Frame, _ x: Double, _ ty: Int, _ kind: UInt8,
                                _ bandDistance: Int? = nil) -> AutomaticTip? {
        let tx = Int(x)
        let radius = max(6, f.width/32)
        guard tx > radius, tx+radius < f.width, ty > radius, ty+radius < f.height else { return nil }
        if kind == 1 && resemblesFinger(f, x: tx, y: ty) { return nil }
        let unit = max(1, f.width/480)
        // Compare the surface immediately beyond the apex with exposed desk
        // on either side. A bright strip between tip and shadow breaks contact.
        var field = [Double]()
        for sign in [-1,1] {
            // A hand or the near edge of the desk can be darker than the
            // background. Require exposed surface beside both sides of the tip.
            var exposed = 0
            for j in -2...2 {
                let p = f.bytes + ((ty+j*radius/4)*f.stride+(tx+sign*radius)*4)
                if p[1] > 80 && abs(Int(p[2])-Int(p[1])) < 34 { exposed += 1 }
            }
            guard exposed >= 2 else { return nil }
            for i in 2...5 {
                for j in 0...2 {
                    field.append(f.gray(tx+sign*radius*i/5,ty-radius*j/3))
                }
            }
        }
        field.sort()
        let desk = field[field.count*4/5]
        guard desk > 85 else { return nil }
        var contrast = 0.0
        for direction in -1...1 {
            var brightest = 0.0
            for k in 1...(3*unit) {
                var sum = 0.0
                for d in -unit...unit {
                    sum += f.gray(tx+direction*k+d,ty-k)
                }
                brightest = max(brightest,sum/Double(unit*2+1))
            }
            contrast = max(contrast, 1-brightest/desk)
        }
        // Trace sideways shadows too. Look farther past a broad eraser
        // so its own dark rim cannot stand in for a cast shadow.
        if kind == yellow || kind == eraser {
            for sign in [-1,1] {
                for rise in 0...1 {
                    var brightest = 0.0
                    for distance in unit...min(radius,(kind == eraser ? 8 : 5)*unit) {
                        let col = tx + sign*distance, row = ty - rise*distance/2
                        var sum = 0.0
                        for d in -unit...unit { sum += f.gray(col,row+d) }
                        brightest = max(brightest,sum/Double(unit*2+1))
                    }
                    contrast = max(contrast,1-brightest/desk)
                }
            }
        }
        let surfaceShadow = kind != eraser || hasEraserShadow(f, tx, ty, unit: unit, desk: desk)
        var tip = AutomaticTip(position: Point(x+0.5,Double(ty)+0.5)/f.size,
                               shade: contrast, surfaceShadow: surfaceShadow, kind: kind, bandDistance: bandDistance)
        // Sample the desk beyond the rim. A narrow dark streak through
        // the cap can survive a lift even as the broad shadow recedes.
        if kind == eraser, 11 * unit <= radius {
            for sign in [-1, 1] {
                var total = 0.0
                for i in 7...11 {
                    for j in -1...1 { total += f.gray(tx+sign*i*unit, ty+j*unit) }
                }
                tip.sideShade = max(tip.sideShade, 1 - total / (15 * desk))
            }
        }
        return tip
    }

    // During a sweep the saturated rim can lag behind the blurred rubber.
    // Require shadow on the surface beyond the cap, or a short neutral
    // shadow directly above it. Neither test changes the tracked position.
    private static func hasEraserShadow(_ f: Frame, _ x: Int, _ y: Int, unit: Int, desk: Double) -> Bool {
        guard 12 * unit <= f.width / 32 else { return true }
        let near = f.bytes + (y - 2*unit)*f.stride + x*4
        if abs(Int(near[2]) - Int(near[1])) < 10, f.gray(x, y - 2*unit) < desk * 0.82 { return true }
        for sign in [-1, 1] {
            for (dx, dy) in [(11,0), (10,5), (8,8), (5,10), (0,11)] {
                let cx = x + sign*dx*unit, cy = y - dy*unit
                var total = 0.0
                for i in -1...1 {
                    for j in -1...1 { total += f.gray(cx+i*unit, cy+j*unit) }
                }
                if total < 9 * desk * 0.84 { return true }
            }
        }
        return false
    }
}
