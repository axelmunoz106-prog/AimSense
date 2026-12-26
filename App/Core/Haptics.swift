import CoreHaptics
import AudioToolbox

/// Core Haptics con respaldo: si el motor muere (o no hay soporte), pulsa con el
/// sistema y lo deja anotado en `coreActive`.
final class Haptics {
    static let shared = Haptics()
    private var engine: CHHapticEngine?
    private(set) var coreActive = false
    private var last: CFAbsoluteTime = 0
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            Log.w("haptics", "sin Core Haptics: se usará la vibración del sistema")
            return
        }
        do {
            let e = try CHHapticEngine()
            e.playsHapticsOnly = true
            e.stoppedHandler = { [weak self] _ in
                self?.coreActive = false
                Log.w("haptics", "el motor se paró: reintento en 1 s")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    guard let self = self, let e = self.engine else { return }
                    do {
                        try e.start()
                        self.coreActive = true
                        Log.i("haptics", "motor de nuevo activo")
                    } catch {
                        self.coreActive = false
                        Log.w("haptics", "no se pudo reiniciar (normal en segundo plano): \(error.localizedDescription)")
                    }
                }
            }
            e.resetHandler = { [weak self] in
                self?.coreActive = false
                guard let e = self?.engine else { return }
                do {
                    try e.start()
                    self?.coreActive = true
                } catch { self?.coreActive = false }
            }
            try e.start()
            engine = e
            coreActive = true
            Log.i("haptics", "motor Core Haptics activo")
        } catch {
            coreActive = false
            Log.e("haptics", "CHHapticEngine: \(error.localizedDescription)")
        }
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
