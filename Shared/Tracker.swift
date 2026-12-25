import Foundation
import CoreGraphics

/// Sigue al objetivo elegido entre frames y estima hacia dónde se mueve.
final class Tracker {
    static let shared = Tracker()

    private let lock = NSLock()
    private var snap = Snap(target: nil, vel: .zero)
    private var lastBox: CGRect?
    private var lastTime: CFTimeInterval = 0
    private var vx: CGFloat = 0
    private var vy: CGFloat = 0
    private var misses = 0

    /// Frames sin verlo antes de soltar el objetivo.
    private let maxMisses = 4
    /// Salto máximo entre frames (normalizado) para seguir considerándolo el mismo.
    private let gate: CGFloat = 0.12
    /// Distancia máxima a la mira para enganchar un objetivo nuevo.
    private let reach: CGFloat = 0.30

    private init() {}

    var current: Snap {
        lock.lock(); defer { lock.unlock() }
        return snap
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        snap = Snap(target: nil, vel: .zero)
        lastBox = nil
        vx = 0; vy = 0
        misses = 0
    }

    /// Recibe las cajas de un frame. Las cajas ya vienen normalizadas (0...1 y con
    /// el origen abajo-izquierda), igual que el resto del pipeline.
    func ingest(_ found: [Target], frameW: CGFloat, frameH: CGFloat) {
        lock.lock(); defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        guard let picked = pick(found, now: now) else {
            misses += 1
            if misses >= maxMisses {
                snap = Snap(target: nil, vel: .zero)
                lastBox = nil
                vx = 0; vy = 0
            }
            return
        }
        misses = 0

        let chosen = picked.0
        let dt = picked.1
        let c = CGPoint(x: chosen.box.midX, y: chosen.box.midY)
        if let prev = lastBox, dt > 0 {
            let dx = (c.x - prev.midX) / CGFloat(dt)
            let dy = (c.y - prev.midY) / CGFloat(dt)
            vx += (dx - vx) * 0.35
            vy += (dy - vy) * 0.35
        }
        lastBox = chosen.box
        lastTime = now

        var t = chosen
        t.vx = vx
        t.vy = vy
        snap = Snap(target: t, vel: CGVector(dx: vx, dy: vy))
    }

    private func pick(_ found: [Target], now: CFTimeInterval) -> (Target, CFTimeInterval)? {
        guard !found.isEmpty else { return nil }
        let dt = lastTime > 0 ? min(0.25, max(1.0 / 240.0, now - lastTime)) : 0

        // 1. Si el que seguíamos sigue cerca, es él.
        if let prev = lastBox {
            let same = found.filter { t in
                abs(t.box.midX - prev.midX) < gate && abs(t.box.midY - prev.midY) < gate
            }
            if let best = same.max(by: { $0.score < $1.score }) { return (best, dt) }
        }
        // 2. Si no, el más centrado dentro del alcance de la mira.
        let center = CGPoint(x: 0.5, y: 0.5)
        let near = found.filter { distance($0.box, center) < reach }
        let best = near.min { distance($0.box, center) < distance($1.box, center) }
        guard let best else { return nil }
        return (best, 0)
    }

    private func distance(_ box: CGRect, _ p: CGPoint) -> CGFloat {
        hypot(box.midX - p.x, box.midY - p.y)
    }
}
