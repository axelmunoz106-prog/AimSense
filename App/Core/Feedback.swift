import Foundation

/// Decide cuándo emitir para no saturar: un pulso cada ~80 ms, y dos rápidos
/// para avisar de un cambio de lado (el oído lo detecta mejor que un salto).
final class Feedback {
    static let shared = Feedback()

    private var last: CFAbsoluteTime = 0

    private init() {}

    func pulse(_ intensity: Float) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - last > 0.08 else { return }
        last = now
        Haptics.shared.pulse(intensity)
        Diag.shared.pulse()
    }

    func doublePulse() {
        pulse(0.8)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.pulse(0.8)
        }
    }

    /// Tres pulsos: el autodiagnóstico pasado y "probar vibración".
    func triplePulse() {
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16 * Double(i)) { [weak self] in
                self?.pulse(0.85)
            }
        }
    }

    func reset() { last = 0 }
}
