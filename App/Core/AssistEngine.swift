import Foundation
import CoreGraphics

/// Bucle de la app: lee el último frame publicado en el bus y lo pasa por el
/// pipeline (diagnóstico, partida, fuego, detector) en ese orden.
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
        Haptics.shared.prepare()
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
        Diag.shared.firing = false
        Haptics.shared.stop()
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

        // Solo se vibra en partida, con CODM al frente y sin estar disparando.
        let strength = Settings.shared.strength
        guard ArmController.shared.state == .armed else {
            Haptics.shared.tick(offset: nil, strength: 0)
            return
        }
        if let front = FrontmostApp.bundleID, front != CODM.bundleID {
            Tracker.shared.reset()
            Haptics.shared.tick(offset: nil, strength: 0)
            return
        }
        guard !FireDetector.shared.isFiring, let target = Tracker.shared.current.target else {
            Haptics.shared.tick(offset: nil, strength: strength)
            return
        }
        let offset = CGVector(dx: target.box.midX - 0.5, dy: target.box.midY - 0.5)
        Haptics.shared.tick(offset: offset, strength: strength)
    }
}
