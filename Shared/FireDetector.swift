import Foundation
import CoreVideo
import CoreGraphics

struct FireThresholds {
    var lumMin = 190          // luminancia para contar un píxel como flash
    var rise = 26             // subida mínima de la media del centro sobre su base
    var minBright = 4         // píxeles claros mínimos en el centro
    var hold: Double = 0.30   // cuánto sigue contando como disparo
    var ammoDrop: Float = 0.015
}

/// Detector de fuego por píxeles. No hay dato del juego: se mira el flash de la
/// boca del arma (brillo súbito en el centro) y la caída de brillo en la zona
/// del contador de munición. Es inferencia y se ajusta a ojo.
final class FireDetector {
    static let shared = FireDetector()

    /// Zona del contador de munición: la misma que usa la detección de partida
    /// (Settings.ammoCrop, en coords Vision) pasada a origen arriba-izquierda,
    /// que es como la lee este detector.
    static var ammoZone: CGRect {
        let c = Settings.shared.ammoCrop
        return CGRect(x: c.minX, y: 1 - (c.minY + c.height), width: c.width, height: c.height)
    }

    var thresholds = FireThresholds()

    private let lock = NSLock()
    private var base: Double = 0
    private var prevMean: Double = 0
    private var lastShot: CFTimeInterval = 0
    private var lastFlash: CFTimeInterval = 0
    private var lastAmmo: CFTimeInterval = 0
    private var lastCount: CFTimeInterval = 0
    private var ammo: Float = 0.5
    private(set) var burstStart: CFAbsoluteTime = 0
    private var burstPeakY: CGFloat = 0

    private init() {}

    var isFiring: Bool {
        lock.lock(); defer { lock.unlock() }
        return CFAbsoluteTimeGetCurrent() - lastShot < thresholds.hold
    }

    var ammoEstimate: Float {
        lock.lock(); defer { lock.unlock() }
        return ammo
    }

    func reset() {
        lock.lock()
        base = 0
        prevMean = 0
        lastShot = 0
        lastFlash = 0
        lastAmmo = 0
        lastCount = 0
        ammo = 0.5
        lock.unlock()
    }

    /// Analiza un frame: busca el flash en la ROI del FOV (la mira) y el contador
    /// de munición, y deja el resultado en Diag.shared.firing.
    func inspect(_ pb: CVPixelBuffer) {
        let w = CGFloat(CVPixelBufferGetWidth(pb)), h = CGFloat(CVPixelBufferGetHeight(pb))
        Diag.shared.firing = analyze(pb, center: Detector.shared.roi(w, h))
    }

    @discardableResult
    private func analyze(_ pb: CVPixelBuffer, center: CGRect) -> Bool {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let addr = CVPixelBufferGetBaseAddress(pb) else { return isFiring }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let t = thresholds

        let c = stats(addr, rb, w, h, center, t.lumMin)
        let az = FireDetector.ammoZone
        let a = stats(addr, rb, w, h,
                      CGRect(x: az.minX * CGFloat(w), y: az.minY * CGFloat(h),
                             width: az.width * CGFloat(w), height: az.height * CGFloat(h)),
                      160)
        let ammoFrac = Float(a.bright) / Float(max(1, a.count))

        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }

        if base == 0 { base = c.mean; prevMean = c.mean }
        let delta = c.mean - prevMean
        prevMean = c.mean
        // La base sigue SIEMPRE la luz ambiente: antes se congelaba al detectar
        // fuego y en una escena clara el "flash" quedaba encendido para siempre,
        // contando miles de tiros por minuto.
        base += (c.mean - base) * 0.06

        var fired = false
        // Flash: subida brusca respecto al frame anterior (no solo estar claro).
        if delta > Double(t.rise), c.mean > base + Double(t.rise) * 0.5,
           c.bright >= t.minBright, now - lastFlash > 0.06 {
            lastFlash = now
            fired = true
        }
        // Munición: caída clara y no estando ya casi a cero (recarga o HUD
        // animado que se oculta no cuentan).
        if ammo > 0.08, ammoFrac < ammo - t.ammoDrop, now - lastAmmo > 0.12 {
            lastAmmo = now
            fired = true
        }
        ammo += (ammoFrac - ammo) * 0.20
        if fired { trigger() }
        return now - lastShot < t.hold
    }

    private func trigger() {
        let now = CFAbsoluteTimeGetCurrent()
        if lastShot == 0 || now - lastShot > 0.35 {
            burstStart = now
            burstPeakY = 0
        }
        lastShot = now
        // Un tiro cuenta una vez: el flash dura varios frames y antes sumaba
        // decenas de "tiros" por segundo.
        if now - lastCount > 0.09 {
            lastCount = now
            // Solo cuenta (y suena) en partida y con el juego al frente: en el
            // lobby los flashes de la interfaz no son disparos.
            guard MatchDetector.shared.state == .inMatch,
                  GameLink.isFrontmost(framesFresh: true) else { return }
            let err = AimSolver.shared.lastErrDeg
            Scoreboard.shared.shot(errDeg: err)
            // Si el disparo sale con la mira sobre el objetivo, suena la marca.
            if err < 2.5 { Feedback.shared.hitCue() }
        }
    }

    /// Con el ancla del objetivo (en píxeles) aprende cuánto sube la mira por
    /// ráfaga y se lo pasa al modelo de retroceso.
    func trackRecoil(anchorY: CGFloat) {
        guard isFiring else { return }
        if burstPeakY == 0 {
            burstPeakY = anchorY
            return
        }
        let drift = anchorY - burstPeakY
        if drift < -1 {
            RecoilModel.shared.learn(bucketTime: CFAbsoluteTimeGetCurrent() - burstStart,
                                     driftPx: Double(-drift))
        }
    }

    private func stats(_ addr: UnsafeMutableRawPointer, _ rb: Int, _ w: Int, _ h: Int,
                       _ roi: CGRect, _ lumMin: Int) -> (mean: Double, bright: Int, count: Int) {
        var sum = 0.0, n = 0, bright = 0
        var y = max(0, Int(roi.minY))
        let yMax = min(h, Int(roi.maxY))
        while y < yMax {
            var x = max(0, Int(roi.minX))
            let xMax = min(w, Int(roi.maxX))
            while x < xMax {
                let p = addr.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                sum += Double(r + g + b) / 3.0
                n += 1
                if r > lumMin && g > lumMin && b > lumMin { bright += 1 }
                x += 4
            }
            y += 4
        }
        return (n > 0 ? sum / Double(n) : 0, bright, n)
    }
}
