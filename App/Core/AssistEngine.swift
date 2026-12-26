import Foundation
import CoreGraphics

/// Lado host del pipeline: pide el siguiente frame íntegro al bus y lo pasa por
/// partida, fuego, detector y apuntado, en ese orden.
final class AssistEngine {
    static let shared = AssistEngine()

    private let queue = DispatchQueue(label: "com.tudominio.aimsense.engine", qos: .userInitiated)
    private var timer: DispatchSourceTimer?

    var running: Bool { timer != nil }

    private init() {}

    func start() {
        guard timer == nil else { return }
        BackgroundKeeper.shared.start()
        Haptics.shared.start()
        Seeker.shared.start()
        FrameConsumer.shared.reset()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(33))
        t.setEventHandler { [weak self] in self?.step() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        Tracker.shared.reset()
        FireDetector.shared.reset()
        Persistence.shared.reset()
        PlateText.shared.reset()
        ScopeDetector.shared.reset()
        Seeker.shared.silence()
        Diag.shared.firing = false
        BackgroundKeeper.shared.stop()
    }

    private func step() {
        let st = ArmController.shared.state
        guard st != .idle, st != .failed else { return }
        guard let pb = FrameConsumer.shared.next() else { return }

        Diag.shared.frame()
        MatchDetector.shared.feed(pb)
        FireDetector.shared.inspect(pb)
        Detector.shared.submit(pb)

        // Latencia real del pipeline: de publicar el frame a tenerlo detectado.
        if let ts = SharedBus.shared.header?.pointee.ts, ts > 0 {
            let ms = (CFAbsoluteTimeGetCurrent() - ts) * 1000
            Diag.shared.noteLatency(ms)
            Latency.shared.push(ms)
        }

        // Solo se guía en partida y con CODM al frente.
        guard st == .armed else {
            Seeker.shared.silence()
            return
        }
        if let front = FrontmostApp.bundleID, front != CODM.bundleID {
            Tracker.shared.reset()
            Seeker.shared.silence()
            return
        }
        AimSolver.shared.update(target: Tracker.shared.current.target,
                                firing: FireDetector.shared.isFiring,
                                strength: Settings.shared.strength)
    }
}
