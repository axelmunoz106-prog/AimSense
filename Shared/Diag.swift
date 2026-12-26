import Foundation
import Combine

/// Telemetría para la interfaz: latencia del detector, fps y frames analizados.
final class Diag: ObservableObject {
    static let shared = Diag()

    private let lock = NSLock()
    private var _ms: Double = 0
    private var _fps: Double = 0
    private var _frames: UInt64 = 0
    private var lastFrame: CFTimeInterval = 0
    private var lastBump: CFTimeInterval = 0
    private var _firing = false

    /// Sube cada vez que hay datos nuevos (siempre en el hilo principal).
    @Published private(set) var revision: Int = 0

    private init() {}

    var ms: Double {
        get { lock.lock(); defer { lock.unlock() }; return _ms }
        set {
            lock.lock(); _ms = newValue; lock.unlock()
            bump()
        }
    }

    var fps: Double {
        lock.lock(); defer { lock.unlock() }
        return _fps
    }

    var frames: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return _frames
    }

    var firing: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _firing }
        set { lock.lock(); _firing = newValue; lock.unlock() }
    }

    /// Segundos desde el último frame analizado.
    var stale: Double {
        lock.lock(); defer { lock.unlock() }
        guard lastFrame > 0 else { return .infinity }
        return CFAbsoluteTimeGetCurrent() - lastFrame
    }

    /// Cuenta un frame analizado y recalcula los fps.
    func frame() {
        lock.lock()
        _frames &+= 1
        let now = CFAbsoluteTimeGetCurrent()
        if lastFrame > 0 {
            let dt = now - lastFrame
            if dt > 0 { _fps += (1 / dt - _fps) * 0.2 }
        }
        lastFrame = now
        lock.unlock()
        bump()
    }

    /// Avisa a la interfaz como mucho cinco veces por segundo.
    private func bump() {
        lock.lock()
        let now = CFAbsoluteTimeGetCurrent()
        let due = now - lastBump >= 0.2
        if due { lastBump = now }
        lock.unlock()
        guard due else { return }
        DispatchQueue.main.async { [weak self] in self?.revision &+= 1 }
    }
}
