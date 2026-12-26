import Vision
import UIKit

enum MatchState: Equatable { case unknown, out, inMatch }

/// Deduce si estás en partida a partir de cuatro señales de la imagen, con
/// histéresis: entrar cuesta más que salir, para que el marcador o la pantalla
/// de muerte no desarmen.
final class MatchDetector {
    static let shared = MatchDetector()

    private(set) var state: MatchState = .unknown
    private(set) var score: Double = 0
    private(set) var ammo = false, hud = false, motion = false, landscape = false

    private var prev: [UInt8] = []
    private var above = 0, below = 0
    private var sinceFlip: CFAbsoluteTime = 0
    private var n = 0
    var onChange: ((MatchState) -> Void)?
    /// Huella del minimapa: identifica el mapa para sus presets de umbrales.
    private(set) var mapHash: UInt32?

    private init() {}

    func reset() {
        state = .unknown
        score = 0
        ammo = false; hud = false; motion = false; landscape = false
        prev = []
        above = 0; below = 0
        sinceFlip = 0
        n = 0
    }

    /// Llamado desde FrameConsumer cada frame
    func feed(_ pb: CVPixelBuffer) {
        n &+= 1
        guard n % 3 == 0 else { return }

        // La extensión deja en la cabecera del bus si el frame va apaisado (el
        // juego es horizontal en partida). Sin bus se usa la pantalla de la app.
        if let head = SharedBus.shared.header {
            landscape = head.pointee.landscape != 0
        } else {
            landscape = UIScreen.main.bounds.width > UIScreen.main.bounds.height
        }
        hud = hudVariance(pb)
        motion = motionEnergy(pb)
        if n % 9 == 0 {
            ammo = ammoDigits(pb)
            mapHash = fingerprint(pb)
        }

        score = (ammo ? 0.45 : 0) + (hud ? 0.25 : 0) + (motion ? 0.20 : 0) + (landscape ? 0.10 : 0)
        debounce()
    }

    private func debounce() {
        let now = CFAbsoluteTimeGetCurrent()
        if score >= 0.55 {
            above &+= 1; below = 0
        } else if score <= 0.35 {
            below &+= 1; above = 0
        }

        if state != .inMatch, above >= 6, now - sinceFlip > 1.2 {
            state = .inMatch; sinceFlip = now
            notify()
        } else if state == .inMatch, below >= 12, now - sinceFlip > 2.5 {
            state = .out; sinceFlip = now
            notify()
        }
    }

    private func notify() {
        let s = state
        Log.i("partida", "estado \(s) score \(String(format: "%.2f", score)) · munición \(ammo) · minimapa \(hud) · movimiento \(motion) · horizontal \(landscape)")
        DispatchQueue.main.async { [weak self] in self?.onChange?(s) }
    }

    /// Hash del minimapa (FNV-1a sobre una rejilla de brillo): el mismo mapa da
    /// la misma huella y sirve para guardar sus umbrales.
    private func fingerprint(_ pb: CVPixelBuffer) -> UInt32? {
        let r = CGRect(x: 0.015, y: 0.70, width: 0.14, height: 0.22)
        var vals: [UInt8] = []
        sample(pb, r) { vals.append(UInt8(clamping: Int($0 / 16))) }
        guard vals.count >= 64 else { return nil }
        var h: UInt32 = 2166136261
        for v in vals.prefix(256) { h = (h ^ UInt32(v)) &* 16777619 }
        return h
    }

    /// Rejilla del minimapa: esquina superior izquierda en coords Vision
    private func hudVariance(_ pb: CVPixelBuffer) -> Bool {
        let r = CGRect(x: 0.015, y: 0.70, width: 0.14, height: 0.22)
        var sum = 0.0, sum2 = 0.0, count = 0.0
        sample(pb, r) { v in sum += v; sum2 += v * v; count += 1 }
        guard count > 20 else { return false }
        let mean = sum / count
        return (sum2 / count) - mean * mean > 420
    }

    /// Diferencia media entre frames en la banda central
    private func motionEnergy(_ pb: CVPixelBuffer) -> Bool {
        var cur: [UInt8] = []
        sample(pb, CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)) { cur.append(UInt8(clamping: Int($0))) }
        defer { prev = cur }
        guard prev.count == cur.count, !cur.isEmpty else { return false }
        var d = 0
        for i in 0..<cur.count { d += abs(Int(cur[i]) - Int(prev[i])) }
        return Double(d) / Double(cur.count) > 2.2
    }

    private func ammoDigits(_ pb: CVPixelBuffer) -> Bool {
        var found = false
        let req = VNRecognizeTextRequest { r, _ in
            found = (r as? [VNRecognizedTextObservation])?
                .compactMap { $0.topCandidates(1).first?.string }
                .compactMap { Int($0) }.isEmpty == false
        }
        req.recognitionLevel = .fast
        req.regionOfInterest = Settings.shared.ammoCrop
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        return found
    }

    /// Muestrea un rectángulo normalizado con origen abajo-izquierda (coords Vision).
    private func sample(_ pb: CVPixelBuffer, _ r: CGRect, _ out: (Double) -> Void) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        var y = max(0, Int((1 - r.maxY) * CGFloat(h)))
        let yMax = min(h, Int((1 - r.minY) * CGFloat(h)))
        while y < yMax {
            var x = max(0, Int(r.minX * CGFloat(w)))
            let xMax = min(w, Int(r.maxX * CGFloat(w)))
            while x < xMax {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                out((Double(p[0]) + Double(p[1]) + Double(p[2])) / 3)
                x += 4
            }
            y += 4
        }
    }
}
