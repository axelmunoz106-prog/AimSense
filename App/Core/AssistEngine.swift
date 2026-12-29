import Foundation
import CoreGraphics

/// Lado host del pipeline: pide el siguiente frame íntegro al bus y lo pasa por
/// partida, fuego, detector y apuntado, en ese orden.
final class AssistEngine {
    static let shared = AssistEngine()

    private let queue = DispatchQueue(label: "com.tudominio.aimsense.engine", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var lastFront = ""

    var running: Bool { timer != nil }

    private init() {}

    func start() {
        guard timer == nil else { return }
        BackgroundKeeper.shared.start()
        Haptics.shared.start()
        Seeker.shared.start()
        FrameConsumer.shared.reset()
        Log.i("motor", "iniciado")
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(33))
        t.setEventHandler { [weak self] in self?.step() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        Log.i("motor", "parado")
        Tracker.shared.reset()
        FireDetector.shared.reset()
        Persistence.shared.reset()
        PlateText.shared.reset()
        ScopeDetector.shared.reset()
        Seeker.shared.silence()
        TouchInjector.shared.cancel()
        Diag.shared.firing = false
        LoopbackClient.shared.stop()
        BackgroundKeeper.shared.stop()
    }

    private func step() {
        let st = ArmController.shared.state
        guard st != .idle, st != .failed else { return }

        // Coste por etapa: es lo que hay que mirar en el móvil.
        let t0 = CFAbsoluteTimeGetCurrent()
        guard let pb = FrameConsumer.shared.next() else { return }
        let t1 = CFAbsoluteTimeGetCurrent()

        Diag.shared.frame()
        MatchDetector.shared.feed(pb)
        let t2 = CFAbsoluteTimeGetCurrent()

        FireDetector.shared.inspect(pb)
        let t3 = CFAbsoluteTimeGetCurrent()

        Detector.shared.submit(pb)
        let t4 = CFAbsoluteTimeGetCurrent()

        Diag.shared.note(stage: .next, ms: (t1 - t0) * 1000)
        Diag.shared.note(stage: .game, ms: (t2 - t1) * 1000)
        Diag.shared.note(stage: .fire, ms: (t3 - t2) * 1000)
        Diag.shared.note(stage: .detect, ms: (t4 - t3) * 1000)

        // Latencia real del pipeline: de publicar el frame a tenerlo detectado.
        if let ts = SharedBus.shared.header?.pointee.ts, ts > 0 {
            let ms = (CFAbsoluteTimeGetCurrent() - ts) * 1000
            Diag.shared.noteLatency(ms)
            Latency.push(ms)
        }

        // Solo se guía en partida, con el juego al frente y con imagen viva
        // (aquí siempre hay frame nuevo: si no llegara, se habría salido antes).
        guard st == .armed, MatchDetector.shared.state == .inMatch,
              GameLink.isFrontmost(framesFresh: true) else {
            if st == .armed, let front = FrontmostApp.bundleID, let id = CODM.bundleID,
               front != id, lastFront != front {
                lastFront = front
                Log.w("motor", "al frente \(front), no \(id): sin guiado")
            }
            Tracker.shared.reset()
            Seeker.shared.silence()
            return
        }
        lastFront = ""
        let snap = Tracker.shared.current
        Diag.shared.noteTarget(snap.target != nil)
        AimSolver.shared.update(target: snap.target,
                                firing: FireDetector.shared.isFiring,
                                strength: Settings.shared.strength)
        Diag.shared.note(stage: .solve, ms: (CFAbsoluteTimeGetCurrent() - t4) * 1000)
    }
}
