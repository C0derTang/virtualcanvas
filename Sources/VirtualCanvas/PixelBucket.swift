import CoreGraphics

extension Mark {
    /// An imported drawing has no vector outlines. Composite at export resolution
    /// so newer strokes and erasures also form boundaries, independent of zoom.
    static func pixelBucket(at point: CGPoint, color: CGColor, marks: [Mark], rect: CGRect) -> Mark? {
        let width = max(1, Int((rect.width * 2).rounded()))
        let height = max(1, Int((rect.height * 2).rounded()))
        let sx = CGFloat(width) / rect.width, sy = CGFloat(height) / rect.height
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt32.self) else { return nil }
        defer { withExtendedLifetime(ctx) {} }

        // Compare ink in exactly the same color space and format as the drawing.
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let replacement = pixels[0]
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: sx, y: -sy)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setShouldAntialias(false)
        for mark in marks where mark.bounds.intersects(rect) { mark.paint(ctx) }

        let x = min(width - 1, Int((point.x - rect.minX) * sx))
        let y = min(height - 1, Int((point.y - rect.minY) * sy))
        let seed = y * width + x
        let target = pixels[seed]
        guard target != replacement else { return nil }

        // Visit horizontal runs, marking them transparent in this opaque scratch
        // buffer. Store only the region as one normal, undoable fill.
        let path = CGMutablePath()
        var pending = [seed]
        while let i = pending.popLast() {
            guard pixels[i] == target else { continue }
            let row = i / width, start = row * width
            var left = i, right = i + 1
            while left > start && pixels[left - 1] == target { left -= 1 }
            while right < start + width && pixels[right] == target { right += 1 }
            path.addRect(CGRect(x: rect.minX + CGFloat(left - start) / sx, y: rect.minY + CGFloat(row) / sy,
                                width: CGFloat(right - left) / sx, height: 1 / sy))
            for j in left..<right {
                pixels[j] = 0
                if row > 0, pixels[j - width] == target,
                   j == left || pixels[j - width - 1] != target { pending.append(j - width) }
                if row + 1 < height, pixels[j + width] == target,
                   j == left || pixels[j + width - 1] != target { pending.append(j + width) }
            }
        }
        return .fill(path, color)
    }
}
