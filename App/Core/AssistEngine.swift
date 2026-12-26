import Foundation
import CoreGraphics

/// Bucle de la app: lee el último frame publicado en el bus y lo pasa por el
/// pipeline (diagnóstico, partida, fuego, detector, apuntado) en ese orden.
final class AssistEngine {
    static let shared = AssistEngine()

    private let queue = DispatchQueue(label: "com.tudominio.aimsense.engine", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var buf = [UInt8](repeating: 0, count: K.fbytes)
    private var lastSeq: UInt32 = .max

    var running: Bool { timer != nil }

    private init() {}

    func start() {
        guard timer == nil else { return }
        BackgroundKeeper.shared.start()
        Haptics.shared.start()
        Seeker.shared.start()
        lastSeq = .max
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
        Seeker.shared.silence()
        Diag.shared.firing = false
        BackgroundKeeper.shared.stop()
    }

    private func step() {
        guard ArmController.shared.state != .idle else { return }
        guard let h = SharedBus.shared.header else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let seq = h.pointee.seq
        let ts = h.pointee.ts

        // Si la difusión no está publicando, no hay nada que analizar.
        guard now - ts < 0.5 else {
            Tracker.shared.reset()
            Seeker.shared.silence()
            lastSeq = .max
            return
        }
        guard seq != lastSeq else { return }
        lastSeq = seq

        guard let src = SharedBus.shared.slot(Int(h.pointee.slot)) else { return }
        buf.withUnsafeMutableBytes { memcpy($0.baseAddress, src, K.fbytes) }

        let pb = SharedBus.shared.buffer(buf)
        Diag.shared.frame()
        MatchDetector.shared.feed(pb)
        FireDetector.shared.inspect(pb)
        Detector.shared.submit(pb)

        // Solo se guía en partida y con CODM al frente.
        guard ArmController.shared.state == .armed else {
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
