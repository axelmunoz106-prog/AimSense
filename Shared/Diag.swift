import Foundation
import Combine

/// Telemetría para la interfaz y el autodiagnóstico: frames, detecciones,
/// pulsos y latencia, con cerrojo.
final class Diag: ObservableObject {
    static let shared = Diag()

    private let lock = NSLock()
    private var _ms: Double = 0
    private var _fps: Double = 0
    private var _frames: UInt64 = 0
    private var _hits: UInt64 = 0
    private var _pulses: UInt64 = 0
    private var _latency: Double = 0
    private var lastFrame: CFTimeInterval = 0
    private var lastBump: CFTimeInterval = 0
    private var _firing = false
    private var _targetFrames: UInt64 = 0
    private var _errSum: Double = 0
    private var _errN: Double = 0

    /// Sube cada vez que hay datos nuevos (siempre en el hilo principal).
    @Published private(set) var revision: Int = 0

    /// Etapas del pipeline, para medir cuánto cuesta cada una por frame.
    enum Stage: Int, CaseIterable {
        case next = 0, game, fire, detect, solve
    }

    private var _stage = [Double](repeating: 0, count: 5)

    /// Milisegundos medios (EMA) de cada etapa.
    var stage: [Double] {
        lock.lock(); defer { lock.unlock() }
        return _stage
    }

    func note(stage s: Stage, ms: Double) {
        lock.lock()
        _stage[s.rawValue] += (ms - _stage[s.rawValue]) * 0.2
        lock.unlock()
    }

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

    var hits: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return _hits
    }

    var pulses: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return _pulses
    }

    var latency: Double {
        lock.lock(); defer { lock.unlock() }
        return _latency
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

    func hit() { lock.lock(); _hits &+= 1; lock.unlock() }

    /// Cuenta un frame con objetivo fijado, para saber qué parte de la partida
    /// está el asistente acompañando.
    func noteTarget(_ on: Bool) {
        guard on else { return }
        lock.lock(); _targetFrames &+= 1; lock.unlock()
    }

    /// Fracción de frames analizados con objetivo fijado (0...1).
    var targetRatio: Double {
        lock.lock(); defer { lock.unlock() }
        return _frames > 0 ? Double(_targetFrames) / Double(_frames) : 0
    }

    /// Error angular medio con objetivo fijado (grados).
    func noteError(_ deg: Double) {
        guard deg < 90 else { return }
        lock.lock()
        _errSum += deg
        _errN += 1
        lock.unlock()
    }

    var avgErr: Double {
        lock.lock(); defer { lock.unlock() }
        return _errN > 0 ? _errSum / _errN : 0
    }

    func pulse() { lock.lock(); _pulses &+= 1; lock.unlock() }

    func noteLatency(_ ms: Double) {
        lock.lock()
        _latency += (ms - _latency) * 0.2
        lock.unlock()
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
