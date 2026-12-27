import AVFoundation
import os

/// Canal continuo de audio: un tono cuya altura y paneo siguen el error angular.
final class Seeker {
    static let shared = Seeker()

    private let lock = OSAllocatedUnfairLock(initialState: (freq: 380.0, amp: 0.0, pan: 0.0))
    private var engine: AVAudioEngine?
    private var node: AVAudioSourceNode?
    private var phase = 0.0
    private var amp = 0.0, freq = 380.0, pan = 0.0
    private var ducked = false
    private var lastDuck: CFAbsoluteTime = 0
    private var started = false

    private init() {}

    func start() {
        if started {
            // Al desarmar se desactiva la sesión de audio y el motor puede quedar
            // parado; al volver a armar hay que reanimarlo.
            if engine?.isRunning == false { restart() }
            return
        }
        started = true

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            Log.w("seeker", "sesión de audio: \(error.localizedDescription)")
        }

        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let n = AVAudioSourceNode(format: fmt) { [weak self] _, _, frames, abl -> OSStatus in
            guard let self else { return noErr }
            let s = self.lock.withLock { $0 }
            let buf = UnsafeMutableAudioBufferListPointer(abl)
            let l = buf[0].mData!.assumingMemoryBound(to: Float.self)
            let r = buf[1].mData!.assumingMemoryBound(to: Float.self)

            for i in 0..<Int(frames) {
                self.freq += (s.freq - self.freq) * 0.0025
                self.amp  += (s.amp  - self.amp)  * 0.0020
                self.pan  += (s.pan  - self.pan)  * 0.0030
                self.phase += 2 * .pi * self.freq / 44100
                if self.phase > 2 * .pi { self.phase -= 2 * .pi }
                let v = Float(sin(self.phase) * self.amp)
                let a = Float((self.pan + 1) * .pi / 4)
                l[i] = v * cos(a)
                r[i] = v * sin(a)
            }
            return noErr
        }
        let e = AVAudioEngine()
        e.attach(n)
        e.connect(n, to: e.mainMixerNode, format: fmt)
        do { try e.start() } catch {
            Log.e("seeker", "el motor de audio no arranca: \(error.localizedDescription)")
            return
        }
        engine = e
        node = n
        Log.i("seeker", "tono listo (\(Int(fmt.sampleRate)) Hz, 2 canales)")
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
            object: nil, queue: .main) { _ in self.restart() }
    }

    private func restart() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if engine?.isRunning == false { try? engine?.start() }
    }

    /// norm: 0 = lejos, 1 = encima. pan: -1 izquierda, +1 derecha.
    func update(norm: Double, pan p: Double, active: Bool) {
        let n = max(0, min(1, norm))
        let f = 300 + n * 820
        let a = active ? 0.10 + n * 0.20 : 0
        lock.withLock { $0 = (f, a, max(-1, min(1, p))) }
        duck(active && n > 0.2)
    }

    func silence() { lock.withLock { $0 = (380, 0, 0) }; duck(false) }

    private func duck(_ on: Bool) {
        guard on != ducked, CFAbsoluteTimeGetCurrent() - lastDuck > 0.3 else { return }
        ducked = on
        lastDuck = CFAbsoluteTimeGetCurrent()
        let opts: AVAudioSession.CategoryOptions = on ? [.mixWithOthers, .duckOthers] : [.mixWithOthers]
        // setCategory puede tardar decenas de ms: fuera del hilo del motor para
        // que no frene el pipeline.
        DispatchQueue.global(qos: .utility).async {
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: opts)
        }
    }

    /// Mapeo con zona muerta: 1 encima del objetivo, 0 a `range` grados o más.
    /// Es lineal (el logarítmico se quedaba casi mudo entre 4° y 10°, que es justo
    /// el rango normal de juego).
    static func normalize(_ errDeg: Double, dead: Double = 0.6, range: Double = 16.0) -> Double {
        let d = max(0.2, dead)
        guard errDeg > d else { return 1 }
        let span = max(1.0, max(range, d + 1.0) - d)
        return max(0, 1 - (errDeg - d) / span)
    }
}
