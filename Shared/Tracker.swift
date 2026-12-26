import Foundation
import CoreGraphics

/// Elige a quién apuntar (ThreatScorer) y suaviza su posición con Kalman.
final class Tracker {
    static let shared = Tracker()

    private let lock = NSLock()
    private var snap = Snap(target: nil, vel: .zero)
    private var cur: Target?
    private var lastTime: CFTimeInterval = 0
    private var vx: CGFloat = 0
    private var vy: CGFloat = 0
    private var kx = Kalman1D(), ky = Kalman1D()
    private var flips: [CFAbsoluteTime] = []
    private var lastSeen: CFTimeInterval = 0

    private init() {}

    var current: Snap {
        lock.lock(); defer { lock.unlock() }
        return snap
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        snap = Snap(target: nil, vel: .zero)
        cur = nil
        vx = 0; vy = 0
        kx.reset(0.5); ky.reset(0.5)
        flips = []
        lastSeen = 0
        ThreatScorer.reset()
    }

    /// Recibe las cajas de un frame. Las cajas ya vienen normalizadas (0...1 y con
    /// el origen abajo-izquierda), igual que el resto del pipeline.
    func ingest(_ found: [Target], frameW: CGFloat, frameH: CGFloat) {
        lock.lock(); defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        let dt = lastTime > 0 ? min(0.25, max(1.0 / 240.0, now - lastTime)) : 1.0 / 30.0
        lastTime = now

        var best = ThreatScorer.rank(found, cross: Detector.shared.cross,
                                     firing: FireDetector.shared.isFiring,
                                     last: cur?.box)
        if let merged = mergedIfFlapping(found, best: best, now: now) { best = merged }

        if let b = best {
            let nx = kx.step(Double(b.box.midX), dt: dt)
            let ny = ky.step(Double(b.box.midY), dt: dt)
            var t = b
            t.box.origin.x = CGFloat(nx) - b.box.width / 2
            t.box.origin.y = CGFloat(ny) - b.box.height / 2

            if let prev = cur {
                let dx = (CGFloat(nx) - prev.box.midX) / CGFloat(dt)
                let dy = (CGFloat(ny) - prev.box.midY) / CGFloat(dt)
                vx += (dx - vx) * 0.35
                vy += (dy - vy) * 0.35
            }
            t.vx = vx
            t.vy = vy
            cur = t
            lastSeen = now
        } else if var t = cur, now - lastSeen < 1.5 {
            // Hueco de detección (humo, recarga, un frame malo): se mantiene el
            // objetivo hasta 1,5 s y se extrapola con su velocidad para que el
            // tono y el pulso sigan apuntando donde va, no donde estaba.
            t.box.origin.x = min(max(t.box.origin.x + vx * CGFloat(dt), -t.box.width / 2),
                                 1 - t.box.width / 2)
            t.box.origin.y = min(max(t.box.origin.y + vy * CGFloat(dt), -t.box.height / 2),
                                 1 - t.box.height / 2)
            t.vx = vx
            t.vy = vy
            cur = t
        } else {
            cur = nil
            kx.reset(0.5); ky.reset(0.5)
            vx = 0; vy = 0
        }
        snap = Snap(target: cur, vel: CGVector(dx: vx, dy: vy))
    }

    /// Si el objetivo cambia más de dos veces en 0,5 s (dos enemigos pegados), se
    /// promedian las dos cajas en una ancha: es más útil que oscilar.
    private func mergedIfFlapping(_ found: [Target], best: Target?, now: CFAbsoluteTime) -> Target? {
        guard let b = best else { return nil }
        if let c = cur {
            let d = hypot(b.box.midX - c.box.midX, b.box.midY - c.box.midY)
            if d > 0.08 { flips.append(now) }
        }
        flips.removeAll { now - $0 > 0.5 }
        guard flips.count > 2, found.count >= 2 else { return nil }
        let top = found.sorted { $0.score > $1.score }
        var t = top[0]
        t.box = top[0].box.union(top[1].box)
        return t
    }
}
