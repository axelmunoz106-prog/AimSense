import Foundation
import AudioToolbox

/// Decide cuándo emitir para no saturar: un pulso cada ~80 ms, y dos rápidos
/// para avisar de un cambio de lado (el oído lo detecta mejor que un salto).
final class Feedback {
    static let shared = Feedback()

    private var last: CFAbsoluteTime = 0
    private var lastCue: CFAbsoluteTime = 0
    private var lastHit: CFAbsoluteTime = 0

    private init() {}

    func pulse(_ intensity: Float) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - last > 0.08 else { return }
        last = now
        Haptics.shared.pulse(intensity)
        Diag.shared.pulse()
    }

    /// Entrada en la zona de disparo: pulso fuerte y un clic corto que se oye
    /// aunque el tono quede tapado por el ruido del arma. Solo al entrar.
    func onTarget() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastCue > 0.6 else { return }
        lastCue = now
        pulse(1.0)
        DispatchQueue.main.async { AudioServicesPlaySystemSound(1104) }
    }

    /// Marca de acierto: el disparo salió con la mira sobre el objetivo.
    func hitCue() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastHit > 0.12 else { return }
        lastHit = now
        DispatchQueue.main.async { AudioServicesPlaySystemSound(1105) }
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

    func reset() { last = 0; lastCue = 0; lastHit = 0 }
}
