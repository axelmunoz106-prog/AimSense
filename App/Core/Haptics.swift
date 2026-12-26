import CoreHaptics
import AudioToolbox
import AVFoundation

/// Core Haptics con respaldo: si el motor muere (pasa al ir a segundo plano),
/// se construye uno nuevo con espera creciente; si no hay soporte o no arranca,
/// pulsa con el sistema y lo deja anotado en \`coreActive\`.
final class Haptics {
    static let shared = Haptics()
    private var engine: CHHapticEngine?
    private(set) var coreActive = false
    private var last: CFAbsoluteTime = 0
    private var started = false
    private var retry: DispatchWorkItem?
    private var streak = 0

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            Log.w("haptics", "sin Core Haptics: se usará la vibración del sistema")
            return
        }
        build()
    }

    /// Crea el motor desde cero. En segundo plano start() sobre la instancia
    /// vieja falla (error 2003329396): hay que construir una nueva instancia.
    private func build() {
        retry?.cancel()
        retry = nil
        if let e = engine { e.stop(completionHandler: nil) }
        engine = nil
        do {
            try? AVAudioSession.sharedInstance().setActive(true)
            let e = try CHHapticEngine()
            e.playsHapticsOnly = true
            e.isAutoShutdownEnabled = false
            e.stoppedHandler = { [weak self] _ in
                guard let self = self else { return }
                self.coreActive = false
                Log.w("haptics", "el motor se paró: reintento")
                self.scheduleRetry(after: 1.0)
            }
            e.resetHandler = { [weak self] in
                guard let self = self else { return }
                self.coreActive = false
                self.scheduleRetry(after: 0.2)
            }
            try e.start()
            engine = e
            coreActive = true
            streak = 0
            Log.i("haptics", "motor Core Haptics activo")
        } catch {
            coreActive = false
            streak += 1
            if streak <= 2 || streak % 4 == 0 {
                Log.w("haptics", "no se pudo crear el motor (intento \(streak)): \(error.localizedDescription)")
            }
            let wait = min(20.0, pow(2.0, Double(min(streak, 4))))
            scheduleRetry(after: wait)
        }
    }

    private func scheduleRetry(after s: Double) {
        guard started, !coreActive else { return }
        retry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.started, !self.coreActive else { return }
            self.build()
        }
        retry = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + s, execute: w)
    }

    /// intensity 0...1
    func pulse(_ intensity: Float) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - last > 0.035 else { return }
        last = now

        if coreActive, let engine {
            let i = CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity)
            let s = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.7)
            let ev = CHHapticEvent(eventType: .hapticTransient,
                                   parameters: [i, s], relativeTime: 0)
            if let p = try? CHHapticPattern(events: [ev], parameters: []),
               let pl = try? engine.makePlayer(with: p) { _ = try? pl.start(atTime: 0) }
            return
        }
        DispatchQueue.main.async { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
    }
}
