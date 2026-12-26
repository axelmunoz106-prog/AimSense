import CoreGraphics

struct Threat { let target: Target; let score: CGFloat }

enum ThreatScorer {
    /// Puntúa: cercanía a la cruz, acercamiento y permanencia. Congela mientras se dispara.
    static func rank(_ cands: [Target], cross: CGPoint, frozen: CGRect?, firing: Bool) -> Target? {
        if firing, let f = frozen, let keep = cands.first(where: { $0.box.intersects(f) }) {
            return keep
        }
        let scored = cands.map { t -> Threat in
            let d = hypot(t.box.midX - cross.x, t.box.midY - cross.y)
            let approach = max(0, -t.vy) * 3          // sube en pantalla = se acerca
            let size = t.box.height * 2
            let near: CGFloat = 1 - d * 1.6
            let conf: CGFloat = CGFloat(t.score) * 0.3
            let score: CGFloat = near + approach + size + conf
            return Threat(target: t, score: score)
        }
        return scored.max { $0.score < $1.score }?.target
    }
}
