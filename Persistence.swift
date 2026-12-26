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
            hist.filter { f in f.contains { $0.iou(t.box) > 0.2 } }.count >= need
        }
    }
}
