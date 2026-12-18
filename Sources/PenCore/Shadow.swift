import Foundation

/// Near edge of the nib and first sustained shadow along a representative scan.
public struct ShadowGap {
    public let nib: Point
    public let shadow: Point
    public let pixels: Double
}

struct ShadowTest {
    struct Ray {
        let origin: SIMD2<Int>
        let step: SIMD2<Int>
        let reach: Int
        let minimumRun: Int

        func position(_ distance: Int) -> SIMD2<Int> {
            origin &+ step &* distance
        }
    }

    private let rays: [Ray]
    private let penSign: Double
    private let penContrast: Double
    private let minimalShade: Double
    private let maximalShade: Double
    private let edgeTolerance: Int

    // Learn which paths start in the solid nib and cross into its cast shadow
    // when down, but open onto plain desk when lifted. Samples in either image
    // are in the same coordinate system after alignment.
    init(down: TipSample, up: TipSample, shift: (Int, Int), radius: Int,
         polarity: Double, ink: Double, shade: Double) throws {
        let boundary = min(ink * 0.87, (ink + shade) / 2)
        let faint = max(7, shade * 0.26)
        let dark = polarity < 0 ? boundary : min(145, 2.2 * shade)
        guard boundary > faint, dark > faint else { throw CalibrationError.noShadow }
        penSign = polarity
        penContrast = boundary
        minimalShade = faint
        maximalShade = dark
        edgeTolerance = max(2, radius/6)

        var paths = [Ray]()
        let inner = max(4, radius/2)
        for y in -inner...inner {
            for x in -inner...inner where x*x+y*y <= inner*inner {
                guard down.value(x,y)*polarity >= boundary,
                      up.value(x+shift.0,y+shift.1)*polarity >= boundary else { continue }
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        var width = 0, liftedWidth = 0, separated = false
                        let reach = min(radius-abs(x), radius-abs(y))
                        for i in 1...min(6,reach) {
                            let a = -down.value(x+dx*i,y+dy*i)
                            let b = -up.value(x+dx*i+shift.0,y+dy*i+shift.1)
                            guard a >= faint && a < dark else { break }
                            width += 1
                            if !separated && b >= faint { liftedWidth += 1 } else { separated = true }
                        }
                        // Account for an antialiased edge that is also present in
                        // the raised sample. One soft edge pixel is not a shadow.
                        guard width >= liftedWidth+2 else { continue }
                        paths.append(Ray(origin: SIMD2(x,y), step: SIMD2(dx,dy),
                                         reach: reach, minimumRun: liftedWidth+2))
                    }
                }
            }
        }
        guard paths.count >= 3 else { throw CalibrationError.noShadow }
        rays = paths
    }

    private init(base: ShadowTest, rotated: [Ray]) {
        rays = rotated
        penSign = base.penSign
        penContrast = base.penContrast
        minimalShade = base.minimalShade
        maximalShade = base.maximalShade
        edgeTolerance = base.edgeTolerance
    }

    func rotated(_ angle: Double) -> ShadowTest {
        // The pen rotates with the grip. The light source stays on the desk.
        let c = cos(angle), s = sin(angle)
        return ShadowTest(base: self, rotated: rays.map {
            let x = Double($0.origin.x), y = Double($0.origin.y)
            return Ray(origin: SIMD2(Int((x*c-y*s).rounded()), Int((x*s+y*c).rounded())),
                       step: $0.step, reach: $0.reach, minimumRun: $0.minimumRun)
        })
    }

    func measure(_ frame: Frame, x: Int, y: Int, base: Double) -> (score: Double, gap: ShadowGap?) {
        var gaps = [ShadowGap]()
        var attached = 0
        for ray in rays {
            // Allow a wider edge search at higher sensor resolutions.
            // A thin line of exposed desk breaks contact even if the rest of
            // the patch is as dark as the touching reference.
            var edge: Int?
            var first = 0, run = 0
            for i in -edgeTolerance...ray.reach {
                let p = ray.position(i)
                let u = x + p.x, v = y + p.y
                guard u >= 0, v >= 0, u < frame.width, v < frame.height else { break }
                let value = frame.gray(u,v) - base
                if value*penSign >= penContrast {
                    guard i <= edgeTolerance else { break }
                    edge = i
                    run = 0
                    continue
                }
                guard let edge else { continue }
                if -value < minimalShade || -value >= maximalShade {
                    run = 0
                    continue
                }
                if run == 0 { first = i }
                run += 1
                guard run >= ray.minimumRun else { continue }
                // A scan almost parallel to a fine stroke of ink can see a long
                // run. Require the candidate to have some width as well.
                guard u > 0, v > 0, u+1 < frame.width, v+1 < frame.height else { break }
                var shaded = 0
                for row in v-1...v+1 {
                    for col in u-1...u+1 {
                        let tone = base - frame.gray(col,row)
                        if tone >= minimalShade && tone < maximalShade { shaded += 1 }
                    }
                }
                guard shaded >= 5 else { continue }
                let a = ray.position(edge), b = ray.position(first)
                let pixels = Double(first-edge-1) * (ray.step.x == 0 || ray.step.y == 0 ? 1 : sqrt(2))
                if pixels == 0 { attached += 1 }
                let origin = Point(Double(x)+0.5, Double(y)+0.5)
                gaps.append(ShadowGap(nib: (origin + Point(a)) / frame.size,
                                      shadow: (origin + Point(b)) / frame.size, pixels: pixels))
                break
            }
        }
        guard gaps.count >= max(2, (rays.count+2)/3) else { return (0,nil) }
        gaps.sort { $0.pixels < $1.pixels }
        let median = gaps[gaps.count/2]
        // A visible median gap vetoes ink regardless of the UI sensitivity.
        guard median.pixels == 0 else { return (0,median) }
        let support = Double(attached) / Double(rays.count)
        let agreement = Double(attached) / Double(gaps.count)
        return (min(1, support / 0.68) * agreement, median)
    }
}
