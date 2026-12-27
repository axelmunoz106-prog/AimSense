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
    private var lastAmmoSearch: CFAbsoluteTime = 0
    private var lastAmmoSeen: CFAbsoluteTime = 0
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
        lastAmmoSearch = 0
        lastAmmoSeen = 0
    }

    /// Llamado desde FrameConsumer cada frame
    func feed(_ pb: CVPixelBuffer) {
        n &+= 1
        guard n % 3 == 0 else { return }

        // La extensión deja si el frame va apaisado (el juego es horizontal en
        // partida): en el bus o en la cabecera TCP del respaldo.
        if let head = SharedBus.shared.header {
            landscape = head.pointee.landscape != 0
        } else {
            landscape = LoopbackClient.shared.lastLandscape
        }
        hud = hudVariance(pb)
        motion = motionEnergy(pb)
        if n % 9 == 0 {
            if ammoDigits(pb) { lastAmmoSeen = CFAbsoluteTimeGetCurrent() }
            // La munición se mantiene 2,5 s: si el OCR falla un muestreo suelto
            // no se cae la señal de partida.
            ammo = CFAbsoluteTimeGetCurrent() - lastAmmoSeen < 2.5
            mapHash = fingerprint(pb)
        }

        // La munición pesa más que el resto junto (0,50): el contador solo está
        // en partida. El lobby (minimapa + movimiento + horizontal = 0,50) se
        // queda por debajo de 0,55 y así no se cuela como partida ni suenan
        // tono ni pulsos en el lobby.
        score = (ammo ? 0.50 : 0) + (hud ? 0.20 : 0) + (motion ? 0.20 : 0) + (landscape ? 0.10 : 0)
        debounce()
    }

    private func debounce() {
        let now = CFAbsoluteTimeGetCurrent()
        let floor = 0.52
        if score >= 0.55 {
            above &+= 1; below = 0
        } else if score <= floor {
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
        if digits(pb, Settings.shared.ammoCrop) { return true }
        // Si el recorte guardado no encuentra dígitos, se busca el contador por
        // la banda inferior del cuadro y, si se confirma, se guarda ese recorte:
        // así se ajusta solo al HUD real de cada versión o modo.
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastAmmoSearch > 2.0 else { return false }
        lastAmmoSearch = now
        guard let box = findAmmo(pb), digits(pb, box) else { return false }
        Settings.shared.ammoCrop = box
        Log.i("partida", "contador de munición localizado: x \(String(format: "%.2f", box.minX)) y \(String(format: "%.2f", box.minY)) w \(String(format: "%.2f", box.width)) h \(String(format: "%.2f", box.height))")
        return true
    }

    /// Texto que es un contador: lleva algún número y ninguna letra (admite
    /// "40", "40/120" y "40 /∞").
    private static func isCount(_ s: String) -> Bool {
        s.contains(where: { $0.isNumber }) && !s.contains(where: { $0.isLetter })
    }

    private func digits(_ pb: CVPixelBuffer, _ crop: CGRect) -> Bool {
        var found = false
        let req = VNRecognizeTextRequest { r, _ in
            let obs = (r as? VNRecognizeTextRequest)?.results ?? []
            found = obs
                .compactMap { $0.topCandidates(1).first?.string }
                .contains(where: { MatchDetector.isCount($0) })
        }
        req.recognitionLevel = .fast
        req.regionOfInterest = crop
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        return found
    }

    /// Busca en la banda inferior una lectura que sea solo números y devuelve
    /// un recorte con margen a su alrededor. Se salta la franja de vida/armadura
    /// (los "100" de abajo del todo) y se prefiere el contador con "/".
    private func findAmmo(_ pb: CVPixelBuffer) -> CGRect? {
        var boxes: [(CGRect, String)] = []
        let req = VNRecognizeTextRequest { r, _ in
            for o in ((r as? VNRecognizeTextRequest)?.results ?? []) {
                guard let s = o.topCandidates(1).first?.string else { continue }
                guard s.count <= 10, MatchDetector.isCount(s) else { continue }
                guard o.boundingBox.midY > 0.085 else { continue }
                boxes.append((o.boundingBox, s))
            }
        }
        req.recognitionLevel = .fast
        req.regionOfInterest = CGRect(x: 0, y: 0, width: 1, height: 0.22)
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        let pick = boxes.first(where: { $0.1.contains("/") }) ?? boxes.first
        guard let first = pick?.0 else { return nil }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let r = first.insetBy(dx: -0.04, dy: -0.025).intersection(full)
        guard r.width >= 0.05, r.height >= 0.03 else { return nil }
        return r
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
