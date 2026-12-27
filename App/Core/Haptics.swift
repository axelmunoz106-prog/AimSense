import CoreHaptics
import AudioToolbox
import AVFoundation

/// Core Haptics con respaldo: en segundo plano iOS no deja crear el motor
/// (error 2003329396); se intenta al arrancar y al volver a primer plano, y
/// mientras tanto se pulsa con la vibración del sistema (espaciada para que no
/// se encadenen zumbidos de 0,4 s).
final class Haptics {
    static let shared = Haptics()
    private var engine: CHHapticEngine?
    private(set) var coreActive = false
    private var last: CFAbsoluteTime = 0
    private var lastSys: CFAbsoluteTime = 0
    private var started = false
    private var foreground = true
    private var retry: DispatchWorkItem?
    private var streak = 0
    private var pulsePlayer: CHHapticPatternPlayer?
    private let pulseQueue = DispatchQueue(label: "com.tudominio.aimsense.haptics")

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

    /// La app avisa cuando pasa a segundo plano o vuelve (RootView).
    func setForeground(_ on: Bool) {
        foreground = on
        if on, started, !coreActive {
            streak = 0
            build()
        } else if !on {
            retry?.cancel()
            retry = nil
        }
    }

    private func build() {
        retry?.cancel()
        retry = nil
        if let e = engine { e.stop(completionHandler: nil) }
        engine = nil
        pulsePlayer = nil
        do {
            try? AVAudioSession.sharedInstance().setActive(true)
            let e = try CHHapticEngine()
            e.playsHapticsOnly = true
            e.isAutoShutdownEnabled = false
            e.stoppedHandler = { [weak self] _ in
                guard let self = self else { return }
                self.coreActive = false
                self.pulsePlayer = nil
                Log.w("haptics", "el motor se paró; mientras tanto, vibración del sistema")
                self.scheduleRetry(after: 1.0)
            }
            e.resetHandler = { [weak self] in
                guard let self = self else { return }
                self.coreActive = false
                self.pulsePlayer = nil
                self.scheduleRetry(after: 0.2)
            }
            try e.start()
            engine = e
            // Patrón y reproductor listos de una vez: en cada pulso solo se lanza
            // start(). Crear el reproductor en cada pulso bloqueaba el hilo del
            // motor y disparaba la etapa "solver" a más de 100 ms.
            let i = CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0)
            let s = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.7)
            let ev = CHHapticEvent(eventType: .hapticTransient, parameters: [i, s], relativeTime: 0)
            if let pattern = try? CHHapticPattern(events: [ev], parameters: []) {
                pulsePlayer = try? e.makePlayer(with: pattern)
            }
            coreActive = true
            streak = 0
            Log.i("haptics", "motor Core Haptics activo")
        } catch {
            coreActive = false
            streak += 1
            if streak == 1 {
                Log.w("haptics", "sin Core Haptics en segundo plano: pulso por vibración del sistema")
            }
            scheduleRetry(after: min(20.0, pow(2.0, Double(min(streak, 4)))))
        }
    }

    private func scheduleRetry(after s: Double) {
        // En segundo plano el motor no se puede crear: se espera a volver a la app.
        guard started, !coreActive, foreground else { return }
        retry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.started, !self.coreActive, self.foreground else { return }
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

        if coreActive, let pl = pulsePlayer {
            pulseQueue.async { _ = try? pl.start(atTime: 0) }
            return
        }
        // Vibración del sistema (~0,4 s): se espacia para que no se solapen.
        guard now - lastSys > 0.25 else { return }
        lastSys = now
        DispatchQueue.main.async { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
    }
}
