import UIKit
import CoreHaptics

/// Traduce el error de puntería en vibración: cuanto más cerca está la cabeza de
/// la mira, más fuerte y más seguido vibra. El golpe seco avisa de que está a la
/// derecha y el suave de que está a la izquierda.
final class Haptics {
    static let shared = Haptics()

    private let lock = NSLock()
    private var engine: CHHapticEngine?
    private var lastPulse: CFTimeInterval = 0

    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let soft = UIImpactFeedbackGenerator(style: .soft)

    private init() {}

    /// Prepara el motor de háptica (se llama una vez al arrancar la app).
    func prepare() {
        rigid.prepare(); medium.prepare(); soft.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        lock.lock(); defer { lock.unlock() }
        guard engine == nil else { return }
        if let e = try? CHHapticEngine() {
            e.playsHapticsOnly = true
            e.stoppedHandler = { [weak self] _ in self?.dropEngine() }
            try? e.start()
            engine = e
        }
    }

    private func dropEngine() {
        lock.lock()
        engine = nil
        lock.unlock()
    }

    func stop() {
        lock.lock()
        let e = engine
        engine = nil
        lock.unlock()
        e?.stop()
    }

    /// Un tick por frame analizado. `offset` es la distancia normalizada de la
    /// mira al centro de la cabeza (x: derecha positiva, y: arriba positiva).
    func tick(offset: CGVector?, strength: Double) {
        guard let offset = offset else { return }
        let d = hypot(offset.dx, offset.dy)
        let near = max(0, 1 - d / 0.20)
        guard near > 0.05 else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let interval = 0.28 - 0.20 * Double(near)
        lock.lock()
        let due = now - lastPulse >= interval
        if due { lastPulse = now }
        let e = engine
        lock.unlock()
        guard due else { return }

        let s = max(0.1, min(1.0, strength))
        let intensity = Float(min(1.0, (0.30 + 0.70 * near) * s))
        let sharpness: Float = offset.dx > 0.02 ? 0.85 : (offset.dx < -0.02 ? 0.15 : 0.50)
        if let e {
            fire(e, intensity: intensity, sharpness: sharpness)
        } else {
            fallback(intensity: intensity, sharpness: sharpness)
        }
    }

    /// Tres golpes secos para la calibración.
    func test() {
        prepare()
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * Double(i)) { [weak self] in
                guard let self = self else { return }
                self.lock.lock()
                self.lastPulse = CFAbsoluteTimeGetCurrent()
                let e = self.engine
                self.lock.unlock()
                if let e {
                    self.fire(e, intensity: 0.9, sharpness: 0.5)
                } else {
                    self.fallback(intensity: 0.9, sharpness: 0.5)
                }
            }
        }
    }

    private func fire(_ engine: CHHapticEngine, intensity: Float, sharpness: Float) {
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: 0)
        guard let pattern = try? CHHapticPattern(events: [event], parameters: []),
              let player = try? engine.makePlayer(with: pattern) else { return }
        try? player.start(atTime: 0)
    }

    private func fallback(intensity: Float, sharpness: Float) {
        let g = sharpness > 0.6 ? rigid : (sharpness < 0.3 ? soft : medium)
        g.impactOccurred(intensity: CGFloat(intensity))
        g.prepare()
    }
}
