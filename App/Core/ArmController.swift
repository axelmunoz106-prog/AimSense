import Foundation
import Combine

enum ArmState: Equatable { case idle, waitingGame, armed }

/// Máquina de estados del armado: arma (espera a la partida) → asiste → suelta.
final class ArmController: ObservableObject {
    static let shared = ArmController()

    @Published private(set) var state: ArmState = .idle
    @Published private(set) var note: String = ""

    private var timer: Timer?

    private init() {}

    /// Arma: abre CODM si está instalado y espera a que haya partida.
    func arm() {
        guard state == .idle else { return }
        note = "Esperando partida…"
        state = .waitingGame

        AssistEngine.shared.start()
        if CODM.isInstalled { CODM.open() }

        MatchDetector.shared.onChange = { [weak self] s in
            guard let self = self else { return }
            if s == .inMatch, self.state == .waitingGame || self.state == .idle { self.startTest() }
            if s == .out, self.state == .armed { self.disarm("saliste de la partida") }
        }
        // Si al lanzar el juego ya hay partida en curso, la primera detección la coge el onChange.
        if MatchDetector.shared.state == .inMatch { startTest() }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Con la partida ya en curso: empieza a asistir.
    func startTest() {
        guard state != .armed else { return }
        state = .armed
        note = "En partida"
        Haptics.shared.start()
        Seeker.shared.start()
    }

    /// Suelta el asistente y dice por qué.
    func disarm(_ reason: String) {
        guard state != .idle else { return }
        timer?.invalidate()
        timer = nil
        state = .idle
        note = reason
        MatchDetector.shared.onChange = nil
        MatchDetector.shared.reset()
        AssistEngine.shared.stop()
        if Settings.shared.armed { Settings.shared.armed = false }
    }

    private func tick() {
        switch state {
        case .idle:
            break
        case .waitingGame:
            if GameLink.isFrontmost(framesFresh: Diag.shared.stale < 1.5),
               MatchDetector.shared.state == .inMatch { startTest() }
        case .armed:
            if MatchDetector.shared.state == .out { disarm("saliste de la partida") }
        }
    }
}
