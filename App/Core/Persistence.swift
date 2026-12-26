import CoreGraphics

/// Un candidato tiene que aparecer en 3 de los últimos 5 frames en la misma zona:
/// así un skin rojo o un cartel de fondo no llegan a ser objetivo.
final class Persistence {
    static let shared = Persistence()

    private var hist: [[CGRect]] = []

    private init() {}

    func reset() { hist = [] }

    func keep(_ c: [Target], need: Int = 3) -> [Target] {
        hist.append(c.map(\.box))
        if hist.count > 5 { hist.removeFirst() }
        return c.filter { t in
            hist.filter { f in f.contains { same($0, t.box) } }.count >= need
        }
    }

    /// Dos cajas son el mismo candidato si se solapan o, cuando son de pocos
    /// píxeles (el muestreo las mueve y el IoU cae a cero), si el centro cae en
    /// la misma zona.
    private func same(_ a: CGRect, _ b: CGRect) -> Bool {
        if a.iou(b) > 0.2 { return true }
        let r = max(max(a.width, a.height), max(b.width, b.height))
        guard r < 0.06 else { return false }
        return hypot(a.midX - b.midX, a.midY - b.midY) < max(r * 1.2, 0.012)
    }
}
