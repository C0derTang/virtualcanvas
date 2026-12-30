import PenCore

/// Desk View can crop the wrist and knuckles. Follow the visible finger
/// outlines using the pen or the curled fingers to determine handedness.
struct FingerOutline {
    // All distances below are in this downsampled coordinate system.
    private let width = 320
    private let gripReach = 115
    private let height: Int
    private var mask: [UInt8]
    private var green: [UInt8]

    init(width w: Int, height h: Int, stride: Int, pixels: UnsafePointer<UInt8>) {
        height = h * width / w
        mask = [UInt8](repeating: 0, count: height * width)
        green = mask
        for y in 0..<height {
            let row = pixels + (y * w / width) * stride
            for x in 0..<width {
                let p = row + (x * w / width) * 4
                let r = Int(p[2]), g = Int(p[1]), b = Int(p[0])
                green[y*width + x] = p[1]
                // Exclude the neutral desk, dark space below its edge and yellow paint.
                if r > 60 && r - g > 22 && r - b > 20 && (r-g)*3 > 5*(g-b) {
                    mask[y*width + x] = 1
                }
            }
        }
    }

    // A resting finger casts a narrow shadow against its edge. A raised
    // hand can darken the whole desk, so compare nearby patches on both
    // sides and above the tip, excluding pixels belonging to the hand.
    func touchesDesk(at tip: Point, pencilSide: Int? = nil) -> Bool {
        guard tip.onPage else { return false }
        let x = Int((tip.x * Double(width)).rounded())
        let y = Int((tip.y * Double(height)).rounded())
        func brightness(_ dx: Int, _ dy: Int) -> Double? {
            let cx = x + dx, cy = y + dy
            guard cx >= 2, cx+2 < width, cy >= 2, cy+2 < height else { return nil }
            var total = 0, count = 0
            for row in (cy-2)...(cy+2) {
                for i in (row*width+cx-2)...(row*width+cx+2) where mask[i] == 0 {
                    total += Int(green[i])
                    count += 1
                }
            }
            return count >= 15 ? Double(total) / Double(count) : nil
        }
        // An upright pencil can cover the inner shadow patch. Check
        // just beyond it for a local shadow with a clear opposite side.
        if let side = pencilSide, let opposite = brightness(-side*17, -2) {
            for radius in [18, 21, 24] {
                if let edge = brightness(side*radius, 1), let above = brightness(side*radius, -14),
                   edge < opposite * 0.7, edge < above * 0.84 { return true }
            }
        }
        for side in [-1, 1] {
            // When the pencil overlaps the edge, sample just above it.
            guard let edge = brightness(side*15, 2) ?? brightness(side*14, -2),
                  let above = brightness(side*15, -14),
                  let opposite = brightness(-side*17, -2) else { continue }
            let contrast = min(above, opposite) - edge
            if contrast > max(10, above * 0.14) { return true }
            // With a shallow lighting angle the darkest part of the
            // contact shadow can fall a little farther down the finger.
            // Require a sharp local drop to exclude broad hover shadows.
            if contrast > max(10, above * 0.10),
               let lower = brightness(side*14, 6), edge - lower > above * 0.09 { return true }
        }
        return false
    }

    func pose(near pen: Point?, continuing: Bool, previousIndex: Point? = nil) -> HandPose? {
        // A second hand can be well away from the pen. Close to it,
        // require the stricter grip test so writing cannot turn into zoom.
        if let pen, let grip = search(near: pen, continuing: continuing, previousIndex: previousIndex) {
            // The frame edge can look like a thumb on a writing hand.
            // Only follow it out of view during an established gesture.
            if !continuing, let thumb = grip.thumb {
                let x = thumb.x * Double(width)
                if x < 1 || x >= Double(width - 1) { return nil }
            }
            return grip
        }
        guard let free = search(near: nil, continuing: false) else { return nil }
        if let pen, abs(free.index.x - pen.x) * Double(width) <= Double(gripReach) { return nil }
        return free
    }

    private func search(near pen: Point?, continuing: Bool, previousIndex: Point? = nil) -> HandPose? {
        let penX = pen.map { Int($0.x * Double(width)) }
        let penY = pen.map { Int($0.y * Double(height)) }
        let priorX = previousIndex.map { Int($0.x * Double(width)) }
        // With the pencil tilted, the tracker can report the barrel
        // well below the fingertip. Only follow an established grip there.
        let first = max(8, height/8, (penY ?? 0) - (continuing ? 80 : 40))
        // Near the bottom of Desk View a moving pointer can lose the
        // lower half of its stem. Only shorten the test for a known grip.
        let last = min(height - (continuing ? 54 : 74), (penY ?? height)+70)
        guard first < last else { return nil }
        for row in first...last {
            var start = 0
            for col in 0...width {
                if col < width && mask[row*width+col] != 0 { continue }
                let count = col-start
                if (9...28).contains(count) {
                    let cx = (start+col)/2
                    if let penX, let penY {
                        // A fast sweep can blur the pencil for several frames.
                        // Follow the same side of the last grip while it is lost.
                        let reference = priorX ?? cx
                        let distance = abs(penX-reference)
                        // An upright pencil can run alongside the index. Its tip
                        // is then well above the finger even at a small lateral gap.
                        let minimum = row - penY >= 16 ? 5 : (continuing ? 16 : 25)
                        if abs(reference - cx) <= 40, (minimum...gripReach).contains(distance),
                           let hand = candidate(cx, row, side: penX > reference ? 1 : -1, penDistance: distance) {
                            return hand
                        }
                    } else {
                        for side in [-1, 1] {
                            if let hand = candidate(cx, row, side: side, penDistance: nil) {
                                return hand
                            }
                        }
                    }
                }
                start = col+1
            }
        }
        return nil
    }

    private func candidate(_ x: Int, _ y: Int, side: Int, penDistance: Int?) -> HandPose? {
        func filled(_ dx: Int, _ dy: Int) -> Bool {
            let col = x+side*dx
            return col >= 0 && col < width && mask[(y+dy)*width+col] == 1
        }
        // Rounded end with clear desk above and on both sides, followed by
        // a long, narrow stem that slopes inward toward the grip.
        guard !filled(0,-8), !filled(-12,-8), !filled(12,-8),
              !filled(-22,12), !filled(-23,20), !filled(-28,18),
              filled(-6,12), filled(6,12), filled(2,24) else { return nil }
        if let penDistance {
            if penDistance >= 44 && (filled(23,12) || filled(30,23)) { return nil }
        } else {
            // The index should lead the curled fingers. Require palm mass
            // on its inside and clear desk on the other side.
            guard !filled(25,10) else { return nil }
            for dx in stride(from: 20, through: 84, by: 6) {
                if filled(dx,-8) && filled(dx+4,-8) { return nil }
            }
            var palm = 0
            for depth in stride(from: 54, through: min(height-y-1,102), by: 8) {
                for dx in stride(from: 40, through: 92, by: 8) {
                    if filled(dx,depth) { palm += 1 }
                    if filled(-dx,depth) { palm -= 1 }
                }
            }
            guard palm >= 12 else { return nil }
        }
        for depth in stride(from: 16, through: min(height-y-1,70), by: 6) {
            guard filled(depth/4,depth), filled(depth/4+3,depth) || filled(depth/4-3,depth) else { return nil }
        }
        let size = Point(Double(width), Double(height))
        let index = Point(Double(x), Double(y)) / size
        // During a grip change several extended fingers can cast a shadow
        // across the index. Keep tracking the hand to suppress pen input,
        // but require a leading index before moving the viewport.
        let openHand = penDistance != nil && stride(from: 28, through: 62, by: 4).contains { dx in
            filled(dx, -6) && filled(dx+12, -6) && filled(dx, 8) && filled(dx+12, 8)
        }
        let touching = !openHand && touchesDesk(at: index, pencilSide: (penDistance ?? gripReach) < 25 ? side : nil)
        // Follow the outside edge. A thumb protrudes outward while the
        // rest of the index slopes toward the palm. Look for an outward
        // turn rather than counting the width of the grip as a second tip.
        var inner = -16
        // A thumb directly below the index may reach its centerline
        // without crossing it. Keep weak turns as motion cues only.
        var outside = 1
        var tipDepth = 0
        let reference = Int(green[(y+12)*width + x])
        let deskBottom = Int(DeskMap.standard[2].y * Double(height))
        for depth in stride(from: 12, through: min(height-y-4,120), by: 2) {
            guard let edge = (-85...12).first(where: { dx in
                filled(dx,depth) && filled(dx+4,depth) && filled(dx+2,depth+3)
            }) else { continue }
            // Red fabric below the desk can look like a second fingertip.
            // Beyond the writing area require a visible pad above the edge.
            // Skip the false edge without losing the index or a closer thumb.
            if y+depth > deskBottom {
                let pad = edge + 5
                guard filled(pad, depth-6), filled(pad, depth) else { continue }
                let value = Int(green[(y+depth)*width + x + side*pad])
                guard value * 2 > reference, value * 2 < reference * 3 else { continue }
            }
            if inner-edge >= 4 && edge < outside {
                outside = edge
                tipDepth = depth
            }
            inner = max(inner,edge)
        }
        if tipDepth > 0 {
            // During a wide spread the desk edge can also look like a
            // thumb. Require a full pad with similar brightness to the index.
            if outside <= -65 {
                let pad = outside + 6
                guard outside > -85, tipDepth >= 70, y + tipDepth + 5 < height,
                      filled(pad, tipDepth - 5), filled(pad, tipDepth + 5) else { return nil }
                let value = Int(green[(y+tipDepth)*width + x + side*pad])
                guard value * 2 > reference, value * 2 < reference * 3 else { return nil }
            }
            let depth = tipDepth - 10
            let thumb = Point(Double(x + side*outside), Double(y+depth)) / size
            // A tucked thumb can peek out near the base of the index as
            // the grip rotates. Keep its position for a subsequent pinch.
            let tucked = outside >= -5 || (depth >= 50 && (-outside < 15 || (depth >= 68 && -outside * 3 < depth)))
            return HandPose(index: index, thumb: thumb, outline: true, tucked: tucked, touching: touching)
        }
        // At the closed end of a pinch the two silhouettes overlap.
        // A pair is wider than a single finger below the rounded end.
        if y+65 < height, filled(-8,36), filled(-5,50), filled(34,50), filled(39,55), filled(40,65),
           filled(27,48), filled(21,50), filled(-3,62) {
            return HandPose(index: index, thumb: index, outline: true, touching: touching)
        }
        return HandPose(index: index, outline: true, touching: touching)
    }
}

/// Keep a short-lived pen reference during a pinch, then allow bare-hand
/// detection without carrying an old grip into the next gesture.
struct FingerTracker {
    private var pen: Point?
    private var previousIndex: Point?
    private var lastPen = -Double.infinity
    private var lastFinger = -Double.infinity

    mutating func track(pen current: Point?, time: Double, outline: () -> FingerOutline?) -> HandPose? {
        let continuing = time > lastFinger && time - lastFinger < 0.12 && time - lastPen < 0.42
        if !continuing {
            pen = nil
            previousIndex = nil
        }
        // A fingertip can briefly win the pen tracker during a pinch.
        if let current, pen.map({ ($0 - current).length < 0.25 }) ?? true {
            pen = current
            previousIndex = nil
            lastPen = time
        }
        guard let pose = outline()?.pose(near: pen, continuing: continuing, previousIndex: previousIndex)
        else { return nil }
        if let pen {
            // Move the estimate with the hand without extending its lifetime.
            if let previousIndex { self.pen = pen + (pose.index - previousIndex) }
            previousIndex = pose.index
            lastFinger = time
        }
        return pose
    }
}
