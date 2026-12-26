import Foundation
import CoreVideo
import CoreGraphics

/// Configuración de una banda de distancia: su paso de muestreo, el tamaño
/// esperado de la placa y su exigencia de forma.
struct BandConfig: Codable {
    var enabled = true
    var step = 5
    var rMin = 120
    var delta = 55
    var minCells = 3
    var wMin = 10, wMax = 400
    var hMin = 3,  hMax = 80
    var minAspect: CGFloat = 1.8
    var roiScale: CGFloat = 1.0
    var minDensity: Float = 0.10

    static let near = BandConfig(enabled: true, step: 8, rMin: 130, delta: 60, minCells: 5,
        wMin: 24, wMax: 500, hMin: 6, hMax: 90, minAspect: 1.6, roiScale: 1.0, minDensity: 0.12)

    static let mid = BandConfig(enabled: true, step: 5, rMin: 118, delta: 50, minCells: 3,
        wMin: 9, wMax: 30, hMin: 3, hMax: 12, minAspect: 1.7, roiScale: 0.72, minDensity: 0.14)

    static let far = BandConfig(enabled: true, step: 3, rMin: 108, delta: 40, minCells: 3,
        wMin: 4, wMax: 11, hMin: 2, hMax: 6, minAspect: 1.3, roiScale: 0.42, minDensity: 0.20)

    /// Barrido general de la ROI: cubre los tamaños que caen entre dos bandas
    /// para que un enemigo se detecte mida lo que mida. Paso 2 para coger también
    /// las placas lejanas de 3–4 px de alto.
    static let sweep = BandConfig(enabled: true, step: 2, rMin: 92, delta: 30, minCells: 2,
        wMin: 3, wMax: 640, hMin: 1, hMax: 160, minAspect: 1.2, roiScale: 1.0, minDensity: 0.10)
}

struct ColorConfig: Codable {
    var near = BandConfig.near
    var mid  = BandConfig.mid
    var far  = BandConfig.far
    var mergeIoU: CGFloat = 0.35

    static func load() -> ColorConfig {
        guard let d = UserDefaults(suiteName: K.group)?.data(forKey: "cconf"),
              let c = try? JSONDecoder().decode(ColorConfig.self, from: d) else { return ColorConfig() }
        return c
    }
    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: K.group)?.set(d, forKey: "cconf")
    }
    mutating func reset() { near = .near; mid = .mid; far = .far }
}

enum ColorDetector {

    /// Busca en las tres bandas (largas al centro, cortas en todo el campo), pasa
    /// el barrido general y fusiona el resultado con supresión de solapamiento.
    /// Con relaxed se baja la exigencia: para seguir a un objetivo que se mueve
    /// (el desenfoque de movimiento apaga el rojo de la placa).
    static func find(_ pb: CVPixelBuffer, roi: CGRect, config: ColorConfig,
                     minDelta: Int = 0, relaxed: Bool = false) -> [Target] {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return [] }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        var all: [Target] = []

        for band in [config.far, config.mid, config.near] where band.enabled {
            let sub = center(roi, band.roiScale)
            all += scan(base, rb, w, h, sub, band)
        }
        var sweep = BandConfig.sweep
        sweep.delta = max(sweep.delta, minDelta)
        if relaxed {
            sweep.rMin -= 12
            sweep.delta = max(18, sweep.delta - 10)
            sweep.minDensity *= 0.6
        }
        all += scan(base, rb, w, h, roi, sweep)
        return joinVertical(merge(all, iou: config.mergeIoU), h: h)
    }

    /// Si una placa y su barra quedan partidas en dos cajas alineadas con un
    /// hueco de pocos píxeles, se unen en una sola: menos parpadeo y una caja
    /// más fiable.
    private static func joinVertical(_ t: [Target], h: Int) -> [Target] {
        var out: [Target] = []
        let maxGap = 3.0 / CGFloat(max(1, h))
        for c in t.sorted(by: { $0.box.height > $1.box.height }) {
            if let i = out.firstIndex(where: { o in
                let overlapX = min(o.box.maxX, c.box.maxX) - max(o.box.minX, c.box.minX)
                let minW = min(o.box.width, c.box.width)
                guard minW > 0, overlapX / minW > 0.6 else { return false }
                let gap = max(c.box.minY - o.box.maxY, o.box.minY - c.box.maxY)
                return gap >= -0.01 && gap <= maxGap
            }) {
                out[i].box = out[i].box.union(c.box)
                out[i].score = max(out[i].score, c.score)
            } else {
                out.append(c)
            }
        }
        return out
    }

    private static func center(_ r: CGRect, _ s: CGFloat) -> CGRect {
        guard s < 1 else { return r }
        return r.insetBy(dx: r.width * (1 - s) / 2, dy: r.height * (1 - s) / 2)
    }

    private static func scan(_ base: UnsafeMutableRawPointer, _ rb: Int,
                             _ w: Int, _ h: Int, _ roi: CGRect, _ b: BandConfig) -> [Target] {
        var hits: [CGPoint] = []
        var y = max(0, Int(roi.minY))
        let yMax = min(h, Int(roi.maxY))
        while y < yMax {
            var x = max(0, Int(roi.minX))
            let xMax = min(w, Int(roi.maxX))
            while x < xMax {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                let bl = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                if r > b.rMin, r > g + b.delta, r > bl + b.delta { hits.append(CGPoint(x: x, y: y)) }
                x += b.step
            }
            y += b.step
        }
        guard hits.count >= b.minCells else { return [] }

        var groups: [[CGPoint]] = []
        for p in hits {
            let reach = CGFloat(b.step) * 4
            if let i = groups.firstIndex(where: { g in
                g.contains { abs($0.x - p.x) < reach && abs($0.y - p.y) < reach } }) {
                groups[i].append(p)
            } else { groups.append([p]) }
        }

        return groups.compactMap { g in
            guard g.count >= b.minCells else { return nil }
            let xs = g.map(\.x), ys = g.map(\.y)
            let bx = xs.min()!, by = ys.min()!
            let bw = xs.max()! - bx, bh = ys.max()! - by
            guard bw >= CGFloat(b.wMin), bw <= CGFloat(b.wMax),
                  bh >= CGFloat(b.hMin), bh <= CGFloat(b.hMax) else { return nil }
            guard CGFloat(bw) / CGFloat(max(bh, 1)) >= b.minAspect else { return nil }
            let step = CGFloat(b.step)
            let density = Float(g.count) / Float(max(1, (bw / step + 1) * (bh / step + 1)))
            guard density >= b.minDensity else { return nil }
            return Target(box: CGRect(x: CGFloat(bx) / CGFloat(w),
                                      y: 1 - CGFloat(by + bh) / CGFloat(h),
                                      width: CGFloat(bw) / CGFloat(w),
                                      height: CGFloat(bh) / CGFloat(h)),
                          score: min(0.96, 0.5 + density * 0.45))
        }
    }

    private static func merge(_ t: [Target], iou: CGFloat) -> [Target] {
        var out: [Target] = []
        for c in t.sorted(by: { $0.score > $1.score }) {
            if out.contains(where: { $0.box.iou(c.box) > iou }) { continue }
            out.append(c)
        }
        return out
    }
}

extension CGRect {
    func iou(_ o: CGRect) -> CGFloat {
        let i = intersection(o)
        guard !i.isNull else { return 0 }
        let ia = i.width * i.height
        let u = width * height + o.width * o.height - ia
        return u > 0 ? ia / u : 0
    }
}
