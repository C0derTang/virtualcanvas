import Foundation

/// A wood pencil's lacquer usually ends well before either contact point.
/// Fit its axis to the visible barrel, excluding the narrow transition and
/// rows widened by the hand. Search a limited strip beyond the paint.
struct PencilAxis {
    let x: Double
    let y: Int
    let slope: Double
    let width: Int

    init?(component: [Int], columns: Int, origin: Int, step: Int, frameWidth: Int) {
        guard let seed = component.first else { return nil }
        let start = seed/columns
        let length = min(frameWidth/12/step, component.count)
        var rows = Array(repeating: (count: 0, sum: 0), count: length)
        for i in component {
            let row = i/columns-start
            if row >= length { continue }
            rows[row].count += 1
            rows[row].sum += (i%columns-1)*step + origin
        }
        let widths = rows.compactMap { $0.count >= 2 ? $0.count*step : nil }.sorted()
        guard widths.count >= 6 else { return nil }
        let w = widths[widths.count/2]
        guard w >= max(3,frameWidth/155), w <= frameWidth/18, widths.count*step >= w else { return nil }
        var sx = 0.0, sy = 0.0, syy = 0.0, syx = 0.0, n = 0.0
        for (index,row) in rows.enumerated() where abs(row.count*step-w)*3 <= w {
            let u = Double(row.sum)/Double(row.count), v = Double(index*step)
            sx += u; sy += v; syy += v*v; syx += v*u; n += 1
        }
        guard n >= 5, n*Double(step) >= Double(w)*0.85 else { return nil }
        let k = (n*syx-sy*sx)/(n*syy-sy*sy)
        let intercept = (sx-k*sy)/n
        guard abs(k) <= 1.35 else { return nil }
        var deviation = 0.0
        for (index,row) in rows.enumerated() where abs(row.count*step-w)*3 <= w {
            deviation += abs(Double(row.sum)/Double(row.count)-intercept-k*Double(index*step))
        }
        guard deviation/n < Double(w)*0.15 else { return nil }
        x = intercept
        y = origin + (start-1)*step
        slope = k
        width = w
    }

    // The free portion of a shaft is bordered by exposed desk on both
    // sides. Isolated warm regions inside the hand lack those two edges.
    func hasExposedSides(in f: Frame) -> Bool {
        for sign in [-1, 1] {
            var clear = 0
            for offset in 0..<6 {
                let dy = offset*width/4
                let row = y+dy
                let col = Int(x+slope*Double(dy))+sign*width
                guard col >= 0, col < f.width, row < f.height else { continue }
                let p = f.bytes + (row*f.stride+col*4)
                if p[1] > 95 && abs(Int(p[2])-Int(p[1])) < 30 { clear += 1 }
            }
            if clear < 2 { return false }
        }
        return true
    }

    func endpoint(in f: Frame, previousDistance: Int?) -> (x: Int, y: Int, flat: Bool, distance: Int?)? {
        let half = max(3,width*3/5)
        // A dark transverse band on a metal ferrule gives a much steadier
        // reference than the specular highlights or the soft eraser shadow.
        var bandX = 0, bandY = 0, dark = 0
        for row in max(0,y-2*width)...y {
            let mid = Int(x + slope*Double(row-y))
            guard mid >= half, mid+half < f.width else { return nil }
            for col in (mid-half)...(mid+half) {
                let p = f.bytes + (row*f.stride+col*4)
                if p[1] < 130 && p[2] < 130 && Int(p[0]) > Int(p[2])+3 {
                    bandX += col; bandY += row; dark += 1
                }
            }
        }
        if dark > width*width/18 {
            guard let cap = Eraser.locate(in: f, bandX: bandX/dark, bandY: bandY/dark,
                                          previousDistance: previousDistance) else { return nil }
            return (cap.x,cap.y,true,cap.bandDistance)
        }

        // Find the narrow wood/graphite end. Require several consecutive
        // rows of pigment so a cast shadow or isolated speck can't extend it.
        let required = max(2,width/15)
        var sum = 0, count = 0, run = 0
        let reach = previousDistance.map { $0 + width*3/2 } ?? f.width/10
        for row in max(0,y-min(4*width,reach))...min(f.height-1,y+width/2) {
            let mid = Int(x + slope*Double(row-y))
            guard mid >= half, mid+half < f.width else { return nil }
            var rowSum = 0, hits = 0
            for col in (mid-half)...(mid+half) {
                let p = f.bytes + (row*f.stride+col*4)
                let r = Int(p[2]), g = Int(p[1]), b = Int(p[0])
                if r-g > 15 && r-b > 19 && g < 179 {
                    rowSum += col; hits += 1
                }
            }
            if hits < required { run = 0; count = 0; sum = 0; continue }
            sum += rowSum; count += hits; run += 1
            if run >= required {
                return (sum/count, row-run+1, previousDistance != nil, nil)
            }
        }
        return nil
    }
}
