/// A short exposed shaft can disappear into a hand. Look for a blue
/// ferrule band between red rubber and yellow paint independently of grip.
struct Eraser {
    let x: Int
    let y: Int
    let bandDistance: Int
    let bandX: Int

    static func find(in f: Frame, previousDistance: Int?, near previous: Point?) -> Eraser? {
        if let cap = search(f, previousDistance: previousDistance, near: nil) { return cap }
        // Motion blur can shrink and desaturate the blue band. Only
        // accept weak evidence close to a recently tracked eraser.
        guard let previous, previousDistance != nil else { return nil }
        return search(f, previousDistance: previousDistance, near: previous)
    }

    private static func search(_ f: Frame, previousDistance: Int?, near previous: Point?) -> Eraser? {
        let locked = previous != nil
        let blueMargin = locked ? 2 : 7
        let minArea = f.width*f.width/(locked ? 48000 : 24000)
        let step = max(1,f.width/320)
        let cols = f.width/step+2, rows = f.height/step+2
        var mask = [Bool](repeating: false, count: cols*rows)
        var seeds = [Int]()
        for j in 1..<(rows-1) {
            let row = f.bytes + (j-1)*step*f.stride
            for i in 1..<(cols-1) {
                let p = row + (i-1)*step*4
                if p[1] < 125 && p[2] < 125 && Int(p[0])-Int(p[2]) > blueMargin && Int(p[0])-Int(p[1]) > 4 {
                    mask[j*cols+i] = true
                    seeds.append(j*cols+i)
                }
            }
        }
        let neighbors = [-cols,-1,1,cols]
        var component = [Int]()
        for seed in seeds where mask[seed] {
            component.removeAll(keepingCapacity: true)
            component.append(seed)
            mask[seed] = false
            var sx = 0, sy = 0, index = 0
            while index < component.count {
                let node = component[index]
                index += 1
                sx += node%cols-1
                sy += node/cols-1
                for offset in neighbors where mask[node+offset] {
                    mask[node+offset] = false
                    component.append(node+offset)
                }
            }
            let area = index*step*step
            guard area >= minArea, area <= f.width*f.width/500 else { continue }
            let fullBand = area >= f.width*f.width/6000
            if let cap = locate(in: f, bandX: sx*step/index, bandY: sy*step/index,
                                previousDistance: previousDistance, fullBand: fullBand, locked: locked) {
                if let previous, (Point(Double(cap.x), Double(cap.y))/f.size - previous).length > 0.10 { continue }
                return cap
            }
        }
        return nil
    }

    static func locate(in f: Frame, bandX: Int, bandY: Int, previousDistance: Int?,
                       fullBand: Bool = false, locked: Bool = false) -> Eraser? {
        let span = f.width/16, step = max(1,f.width/480)
        let left = max(0,bandX-span), right = min(f.width-1,bandX+span)
        var paint = 0, highlights = 0
        for row in stride(from: bandY+span/4, through: min(f.height-1,bandY+span*2), by: step) {
            for col in stride(from: left, through: right, by: step) {
                let p = f.bytes + (row*f.stride+col*4)
                let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                if AutomaticTip.isYellow(r,g,b) { paint += 1 }
                // The metal sleeve can remain exposed above a close grip.
                if row <= bandY + span*3/4, abs(col-bandX) < span/2,
                   r > 230, g > 220, b > 180 { highlights += 1 }
            }
            if paint >= 12 { break }
        }
        // An image cropped through the sleeve cannot confirm a hidden shaft.
        let sleeve = fullBand && bandY + span*3/4 < f.height && (locked || highlights >= 5)
        guard paint >= 12 || sleeve else { return nil }

        // Perspective changes the apparent distance from the band to the
        // tip. Measure the leading edge of the actual rubber in this frame.
        // Fast motion translates both landmarks together. A sudden change
        // in their separation usually means the search hit a desk edge.
        let reachAboveBand = min(span*5/4, (previousDistance ?? span) + span/3)
        let first = max(0,bandY-reachAboveBand), last = bandY-span/5
        guard last > first else { return nil }
        var strong = Rim(), pale = Rim(), faint = Rim()
        for row in first...last {
            let reach = min(span,(bandY-row)/2+span/3)
            // Compare rubber with the less shadowed side of the desk.
            // Warm light shifts the entire surface toward red. Raising
            // the pigment threshold preserves a distinct red edge.
            let a = f.bytes + (row*f.stride+left*4)
            let b = f.bytes + (row*f.stride+right*4)
            let leftWarmth = Int(a[2])-Int(a[1]), rightWarmth = Int(b[2])-Int(b[1])
            let bias = max(0, min(leftWarmth,rightWarmth)-6)
            var saturated = Row(y: row), light = Row(y: row), muted = Row(y: row)
            for col in max(left,bandX-reach)...min(right,bandX+reach) {
                let p = f.bytes + (row*f.stride+col*4)
                let r = Int(p[2]), g = Int(p[1]), b = Int(p[0])
                guard g < 170 && r-g > 14+bias && r-b > 12 else { continue }
                muted.add(col)
                guard r-g > 19+bias && r-b > 14 else { continue }
                light.add(col)
                if g < 150 && r-g > max(25+bias,2*(g-b)) { saturated.add(col) }
            }
            strong.include(saturated, span: span)
            pale.include(light, span: span)
            faint.include(muted, span: span)
        }
        // Favor saturated rubber. Bright exposure or motion blur can leave
        // only a muted patch at the end of the sleeve.
        let minimum = max(3,span*span/150)
        let rim = strong.count >= minimum ? strong : (pale.count >= minimum ? pale : faint)
        guard rim.count >= minimum, rim.count < span*span/3 else { return nil }
        guard let cap = rim.leadingEdge(bandX: bandX, bandY: bandY, depth: max(2,2*step)) else { return nil }
        if paint < 12 {
            // With no shaft visible, require a clear rubber rim. A local
            // match can bridge loss of the reflection if the spacing holds.
            guard strong.count >= 3*minimum, cap.bandDistance >= span/2 else { return nil }
            if locked {
                guard let previousDistance, abs(cap.bandDistance - previousDistance) <= span/4 else { return nil }
            }
        }
        return cap
    }

    private struct Row {
        let y: Int
        var sum = 0, count = 0

        mutating func add(_ x: Int) {
            sum += x
            count += 1
        }
    }

    private struct Rim {
        var rows = [Row]()
        var count = 0

        mutating func include(_ row: Row, span: Int) {
            guard row.count > 0, row.count <= span*2/3 else { return }
            rows.append(row)
            count += row.count
        }

        func leadingEdge(bandX: Int, bandY: Int, depth: Int) -> Eraser? {
            // Ignore isolated specks, then average a thin strip at the edge.
            var seen = 0
            for (index,row) in rows.enumerated() {
                seen += row.count
                if seen*16 <= count { continue }
                var sum = 0, samples = 0
                for part in rows[index...] {
                    if part.y >= row.y+depth { break }
                    sum += part.sum
                    samples += part.count
                }
                return Eraser(x: sum/samples, y: row.y, bandDistance: bandY-row.y, bandX: bandX)
            }
            return nil
        }
    }
}
