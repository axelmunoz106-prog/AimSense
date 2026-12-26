import Foundation
import Combine

enum ArmState: Equatable {
    case idle, preflight, needBroadcast, launching, waitingGame, testing, armed, failed
}

/// Capa de control: idle → preflight → needBroadcast → launching → waitingGame
/// → testing → armed, y failed con motivo. El botón no activa nada hasta que el
/// preflight pasa.
final class ArmController: ObservableObject {
    static let shared = ArmController()

    @Published private(set) var state: ArmState = .idle
    @Published private(set) var note: String = ""

    private var timer: Timer?
    private var since: CFAbsoluteTime = 0
    private var testStartFrames: UInt64 = 0
    private var outSince: CFAbsoluteTime = 0

    private init() {}

    func arm() {
        guard state == .idle || state == .failed else { return }
        state = .preflight
        note = "Comprobando…"

        Haptics.shared.start()
        Seeker.shared.start()
        Detector.shared.refreshFov()

        // Sin App Group el bus no existe, pero no se desarma por eso: se queda
        // armado y lo dice. (Con ESign, el grupo tiene que estar en el perfil.)
        AssistEngine.shared.start()
        outSince = 0

        MatchDetector.shared.onChange = { [weak self] s in
            guard let self = self else { return }
            if s == .inMatch {
                self.outSince = 0
                if self.state == .waitingGame { self.startTest() }
            }
            if s == .out, self.state == .armed, self.outSince == 0 {
                self.outSince = CFAbsoluteTimeGetCurrent()
            }
        }
        // Si al lanzar el juego ya hay partida en curso, la primera detección la coge el onChange.
        if MatchDetector.shared.state == .inMatch { startTest() }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tick()
        }
        tick()
    }

    /// Autodiagnóstico de 6 s: durante ese tiempo el pipeline tiene que respirar
    /// (frames y latencia). Si algo no llega, desarma y dice qué.
    func startTest() {
        guard state != .armed else { return }
        state = .testing
        since = CFAbsoluteTimeGetCurrent()
        testStartFrames = Diag.shared.frames
        note = "Autodiagnóstico…"
    }

    func disarm(_ reason: String) {
        guard state != .idle else { return }
        timer?.invalidate()
        timer = nil
        if let h = MatchDetector.shared.mapHash {
            MapPresets.shared.save(Settings.shared.colorConfig, h)
        }
        state = .idle
        note = reason
        outSince = 0
        MatchDetector.shared.onChange = nil
        MatchDetector.shared.reset()
        AssistEngine.shared.stop()
        if Settings.shared.armed { Settings.shared.armed = false }
    }

    private func fail(_ why: String) {
        timer?.invalidate()
        timer = nil
        state = .idle
        note = why
        outSince = 0
        MatchDetector.shared.onChange = nil
        AssistEngine.shared.stop()
        if Settings.shared.armed { Settings.shared.armed = false }
    }

    private func tick() {
        switch state {
        case .idle, .failed:
            break
        case .preflight, .needBroadcast:
            if SharedBus.shared.writerActive {
                state = .launching
                note = "Abriendo CODM…"
                since = CFAbsoluteTimeGetCurrent()
                CODM.open()
            } else {
                state = .needBroadcast
                note = "Inicia la difusión"
            }
        case .launching:
            let front = FrontmostApp.bundleID
            if front == nil || front == CODM.bundleID {
                state = .waitingGame
                note = "Esperando partida…"
            } else if CFAbsoluteTimeGetCurrent() - since > 10 {
                // LaunchServices puede no dejarnos abrirlo: no es motivo para
                // desarmar, se espera a que lo abras a mano.
                state = .waitingGame
                note = "Esperando partida (abre CODM a mano)"
            }
        case .waitingGame:
            break
        case .testing:
            if CFAbsoluteTimeGetCurrent() - since >= 6 {
                let frames = Diag.shared.frames - testStartFrames
                if frames < 20 || Diag.shared.stale > 1.0 {
                    fail("no llegan frames (\(frames))")
                } else {
                    state = .armed
                    note = "En partida"
                    Feedback.shared.triplePulse()
                    // Si este mapa ya se calibró, se aplican sus umbrales.
                    if let h = MatchDetector.shared.mapHash,
                       let c = MapPresets.shared.load(h) {
                        Settings.shared.colorConfig = c
                    }
                }
            }
        case .armed:
            if outSince > 0, CFAbsoluteTimeGetCurrent() - outSince > 30 {
                disarm("30 s fuera del juego")
            }
        }
    }
}
