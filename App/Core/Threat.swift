import CoreGraphics
import Foundation

struct Threat { let target: Target; let score: CGFloat }

enum ThreatScorer {
    private static var lockedAt: CFAbsoluteTime = 0
    private static var lockedBox: CGRect?

    static func reset() {
        lockedAt = 0
        lockedBox = nil
    }

    /// Puntúa: cercanía a la cruz, acercamiento, tamaño, confianza y permanencia.
    /// Una vez elegido no se cambia de objetivo en 1,2 s, y 2,5 s mientras se
    /// dispara (cambiar de enemigo a mitad de ráfaga es peor que tardar).
    static func rank(_ cands: [Target], cross: CGPoint, firing: Bool, last: CGRect?) -> Target? {
        let hold = firing ? 2.5 : 1.2
        if let lb = lockedBox,
           CFAbsoluteTimeGetCurrent() - lockedAt < hold,
           let keep = cands.first(where: { $0.box.iou(lb) > 0.15 }) {
            // Si entra otro candidato mucho más cerca de la cruz, se cambia ya
            // (no se espera a que expire el bloqueo).
            let keepD = hypot(keep.box.midX - cross.x, keep.box.midY - cross.y)
            let better = cands.contains { c in
                let d = hypot(c.box.midX - cross.x, c.box.midY - cross.y)
                return d < keepD * 0.5 && d < 0.12 && c.box.iou(lb) < 0.15
            }
            if !better { return keep }
        }

        let pool = resolveOverlaps(cands)
        let scored = pool.map { t -> Threat in
            let d = hypot(t.box.midX - cross.x, t.box.midY - cross.y)
            let approach = max(0, -t.vy) * 3          // sube en pantalla = se acerca
            let size = t.box.height * 2
            let near: CGFloat = 1 - d * 2.2
            let conf: CGFloat = CGFloat(t.score) * 0.3
            let stable: CGFloat = (last.map { $0.iou(t.box) } ?? 0) * 0.15
            // Un blanco que se mueve es casi siempre un enemigo; un rojo fijo es
            // muchas veces un objeto del mapa.
            let move: CGFloat = min(0.30, hypot(t.vx, t.vy) * 0.45)
            // Con texto claro encima (la placa de nombre) es enemigo seguro.
            let plate: CGFloat = t.plate ? 0.35 : 0
            let score: CGFloat = near + approach + size + conf + stable + move + plate
            return Threat(target: t, score: score)
        }
        let best = scored.max { $0.score < $1.score }?.target
        lockedBox = best?.box
        lockedAt = CFAbsoluteTimeGetCurrent()
        return best
    }

    /// Dos cajas que se solapan más del 40 %: gana la de ancla más alta (maxY),
    /// que suele ser el enemigo de delante.
    private static func resolveOverlaps(_ c: [Target]) -> [Target] {
        var out: [Target] = []
        for t in c {
            if let i = out.firstIndex(where: { $0.box.iou(t.box) > 0.4 }) {
                if t.box.maxY > out[i].box.maxY { out[i] = t }
            } else {
                out.append(t)
            }
        }
        return out
    }
}
