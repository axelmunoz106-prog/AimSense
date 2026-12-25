import CoreVideo
import CoreGraphics

struct ColorThresholds {
    var rMin = 110, delta = 50
    var minCells = 3, minWidth = 14, maxHeight = 46
    var minAspect: CGFloat = 1.8
}

enum ColorDetector {
    /// Placas de nombre y barras de vida: rojo saturado, forma ancha y baja.
    static func find(_ pb: CVPixelBuffer, roi: CGRect, t: ColorThresholds = .init()) -> [Target] {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return [] }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        var hits: [CGPoint] = []

        var y = max(0, Int(roi.minY)), yMax = min(h, Int(roi.maxY))
        while y < yMax {
            var x = max(0, Int(roi.minX)), xMax = min(w, Int(roi.maxX))
            while x < xMax {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                if r > t.rMin, r > g + t.delta, r > b + t.delta { hits.append(CGPoint(x: x, y: y)) }
                x += 6
            }
            y += 6
        }
        guard hits.count >= t.minCells else { return [] }

        var groups: [[CGPoint]] = []
        for p in hits {
            if let i = groups.firstIndex(where: { g in
                g.contains { abs($0.x - p.x) < 24 && abs($0.y - p.y) < 24 } }) {
                groups[i].append(p)
            } else { groups.append([p]) }
        }

        return groups.compactMap { g in
            guard g.count >= t.minCells else { return nil }
            let xs = g.map(\.x), ys = g.map(\.y)
            let bx = xs.min()!, by = ys.min()!, bw = xs.max()! - bx, bh = ys.max()! - by
            guard bw >= CGFloat(t.minWidth), bh >= 3, bh <= CGFloat(t.maxHeight) else { return nil }
            let aspect = CGFloat(bw) / CGFloat(max(bh, 1))
            guard aspect >= t.minAspect else { return nil }
            let density = Float(g.count) / Float(max(1, (bw / 6 + 1) * (bh / 6 + 1)))
            return Target(box: CGRect(x: CGFloat(bx) / CGFloat(w),
                                      y: 1 - CGFloat(by + bh) / CGFloat(h),
                                      width: CGFloat(bw) / CGFloat(w),
                                      height: CGFloat(bh) / CGFloat(h)),
                          score: min(0.95, 0.55 + density * 0.4))
        }
    }
}
