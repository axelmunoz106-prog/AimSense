import Foundation
import CoreGraphics

/// Bucle de la app: lee el último frame publicado en el bus, se lo pasa al
/// detector y convierte el objetivo del tracker en vibración.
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
        Haptics.shared.stop()
        BackgroundKeeper.shared.stop()
    }

    private func step() {
        guard Settings.shared.armed else { return }
        guard let h = SharedBus.shared.header else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let seq = h.pointee.seq
        let ts = h.pointee.ts

        // Si la difusión no está publicando, no hay nada que guiar.
        guard now - ts < 0.5 else {
            Tracker.shared.reset()
            lastSeq = .max
            return
        }
        guard seq != lastSeq else { return }
        lastSeq = seq

        guard let src = SharedBus.shared.slot(Int(h.pointee.slot)) else { return }
        buf.withUnsafeMutableBytes { memcpy($0.baseAddress, src, K.fbytes) }

        Detector.shared.submit(SharedBus.shared.buffer(buf))
        Diag.shared.noteFrame()

        let strength = Settings.shared.strength
        guard let target = Tracker.shared.current.target else {
            Haptics.shared.tick(offset: nil, strength: strength)
            return
        }
        let offset = CGVector(dx: target.box.midX - 0.5, dy: target.box.midY - 0.5)
        Haptics.shared.tick(offset: offset, strength: strength)
    }
}
