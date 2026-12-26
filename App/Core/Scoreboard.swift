import Foundation

/// Cuenta tiros y aciertos (error angular menor que 1,2°) para saber si el
/// asistente está ayudando o estorbando.
final class Scoreboard {
    static let shared = Scoreboard()
    private let lock = NSLock()
    private var shots = 0, hits = 0
    private var assisted = true

    func setAssisted(_ v: Bool) { assisted = v }

    func shot(errDeg: Double) {
        lock.lock(); shots &+= 1
        if errDeg < 1.2 { hits &+= 1 }
        lock.unlock()
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        guard shots > 0 else { return "—" }
        return String(format: "%d/%d · %.0f%%", hits, shots, Double(hits) / Double(shots) * 100)
    }
    func reset() { lock.lock(); shots = 0; hits = 0; lock.unlock() }
}
