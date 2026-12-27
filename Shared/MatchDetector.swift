import Vision
import UIKit

enum MatchState: Equatable { case unknown, out, inMatch }

/// Deduce si estás en partida a partir de varias señales de la imagen, con
/// histéresis: entrar cuesta más que salir, para que el marcador o la pantalla
/// de muerte no desarmen.
final class MatchDetector {
    static let shared = MatchDetector()

    private(set) var state: MatchState = .unknown
    private(set) var score: Double = 0
    private(set) var ammo = false, bar = false, panel = false
    private(set) var hud = false, motion = false, landscape = false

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
        ammo = false; bar = false; panel = false; hud = false; motion = false; landscape = false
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
        bar = healthBar(pb)
        panel = weaponPanel(pb)
        if n % 9 == 0 {
            if ammoDigits(pb) { lastAmmoSeen = CFAbsoluteTimeGetCurrent() }
            // La munición se mantiene 4 s: si el OCR falla un muestreo suelto
            // no se cae la señal de partida.
            ammo = CFAbsoluteTimeGetCurrent() - lastAmmoSeen < 4.0
            mapHash = fingerprint(pb)
        }

        // Tres señales de partida, cada una vale 0,45 y con la orientación (0,10)
        // superan el umbral de 0,55 por sí solas: contador de munición (OCR),
        // barra de vida blanca y panel oscuro del arma de abajo-centro. El lobby
        // no tiene ninguna (máximo 0,20), así que no se cuela como partida; y con
        // tres señales distintas no se cae la partida si una falla un rato.
        score = (ammo ? 0.45 : 0) + (bar ? 0.45 : 0) + (panel ? 0.45 : 0)
            + (hud ? 0.05 : 0) + (motion ? 0.05 : 0) + (landscape ? 0.10 : 0)
        debounce()
    }

    private func debounce() {
        let now = CFAbsoluteTimeGetCurrent()
        let floor = 0.35
        if score >= 0.55 {
            above &+= 1; below = 0
        } else if score <= floor {
            below &+= 1; above = 0
        }

        if state != .inMatch, above >= 6, now - sinceFlip > 1.2 {
            state = .inMatch; sinceFlip = now
            notify()
        } else if state == .inMatch, below >= 24, now - sinceFlip > 5.0 {
            state = .out; sinceFlip = now
            notify()
        }
    }

    private func notify() {
        let s = state
        Log.i("partida", "estado \(s) score \(String(format: "%.2f", score)) · munición \(ammo) · barra \(bar) · panel \(panel) · minimapa \(hud) · movimiento \(motion) · horizontal \(landscape)")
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

    /// Barra de vida blanca de abajo-centro: solo está en partida. Es la segunda
    /// señal de partida por si el OCR del contador falla.
    private func healthBar(_ pb: CVPixelBuffer) -> Bool {
        let r = CGRect(x: 0.44, y: 0.015, width: 0.20, height: 0.09)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return false }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let y0 = max(0, Int((1 - r.maxY) * CGFloat(h)))
        let y1 = min(h, Int((1 - r.minY) * CGFloat(h)))
        let x0 = max(0, Int(r.minX * CGFloat(w)))
        let x1 = min(w, Int(r.maxX * CGFloat(w)))
        guard x1 > x0 + 8, y1 > y0 else { return false }
        var y = y0
        while y < y1 {
            var bright = 0, total = 0
            var x = x0
            while x < x1 {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                if Int(p[0]) > 190, Int(p[1]) > 190, Int(p[2]) > 190 { bright += 1 }
                total += 1
                x += 2
            }
            if total > 0, Double(bright) / Double(total) > 0.35 { return true }
            y += 2
        }
        return false
    }

    /// Panel oscuro del arma de abajo-centro: está siempre en partida (también
    /// con la mira puesta) y no en el lobby. Es la señal más estable.
    private func weaponPanel(_ pb: CVPixelBuffer) -> Bool {
        let r = CGRect(x: 0.42, y: 0.12, width: 0.18, height: 0.09)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return false }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let y0 = max(0, Int((1 - r.maxY) * CGFloat(h)))
        let y1 = min(h, Int((1 - r.minY) * CGFloat(h)))
        let x0 = max(0, Int(r.minX * CGFloat(w)))
        let x1 = min(w, Int(r.maxX * CGFloat(w)))
        guard x1 > x0 + 8, y1 > y0 else { return false }
        var dark = 0, total = 0, sum = 0
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                let luma = (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3
                if luma < 80 { dark += 1 }
                sum += luma
                total += 1
                x += 4
            }
            y += 4
        }
        guard total > 0 else { return false }
        let mean = Double(sum) / Double(total)
        // El panel es semi-transparente: sobre suelo claro se aclara. Por eso no
        // se exige un valor fijo de oscuridad sino que sea más oscuro que lo que
        // hay a sus lados a la misma altura.
        let pad = max(4, (x1 - x0) / 3)
        let ox0 = max(0, x0 - pad), ox1 = min(w, x1 + pad)
        var outSum = 0, outN = 0
        y = y0
        while y < y1 {
            var x = ox0
            while x < ox1 {
                if x < x0 || x >= x1 {
                    let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                    outSum += (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3
                    outN += 1
                }
                x += 4
            }
            y += 4
        }
        let outMean = outN > 0 ? Double(outSum) / Double(outN) : mean
        return Double(dark) / Double(total) > 0.3 && mean < outMean * 0.8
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

    private static let defaultAmmoCrop = CGRect(x: 0.385, y: 0.095, width: 0.13, height: 0.09)

    private func ammoDigits(_ pb: CVPixelBuffer) -> Bool {
        let saved = Settings.shared.ammoCrop
        if digits(pb, saved) { return true }
        // Si el recorte guardado (de una versión anterior) no vale, se prueba el
        // medido en el HUD real y, si confirma, se queda como bueno.
        if saved != MatchDetector.defaultAmmoCrop, digits(pb, MatchDetector.defaultAmmoCrop) {
            Settings.shared.ammoCrop = MatchDetector.defaultAmmoCrop
            Log.i("partida", "contador de munición: recorte por defecto confirmado")
            return true
        }
        // Si aun así no hay dígitos, se busca el contador por la banda inferior
        // del cuadro y, si se confirma, se guarda ese recorte.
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
    /// "40", "24 /∞", "120/300" o "9/45": cada arma trae su munición).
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
        // El contador mide ~12 px en el cuadro de 360: el mínimo por defecto
        // (1/32 de la altura) se lo comía y nunca daba dígitos.
        req.minimumTextHeight = 0.006
        req.regionOfInterest = crop
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        if found { return true }
        // Segunda pasada con el recorte ampliado ×4: el texto es diminuto y así
        // Vision lo lee de forma fiable sea cual sea el arma o el contador.
        guard let cg = upscaledCrop(pb, crop) else { return false }
        var found2 = false
        let req2 = VNRecognizeTextRequest { r, _ in
            let obs = (r as? VNRecognizeTextRequest)?.results ?? []
            found2 = obs.compactMap { $0.topCandidates(1).first?.string }
                .contains(where: { MatchDetector.isCount($0) })
        }
        req2.recognitionLevel = .accurate
        req2.usesLanguageCorrection = false
        req2.minimumTextHeight = 0.02
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req2])
        return found2
    }

    /// Recorta la zona pedida y la amplía ×4 en una imagen propia, para que
    /// Vision lea el contador pequeño.
    private func upscaledCrop(_ pb: CVPixelBuffer, _ r: CGRect) -> CGImage? {
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let rb = CVPixelBufferGetBytesPerRow(pb)
        guard let prov = CGDataProvider(dataInfo: nil, data: base, size: rb * H,
                                        releaseData: { _, _, _ in }) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let full = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32,
                                 bytesPerRow: rb, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: info, provider: prov, decode: nil,
                                 shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let px = CGRect(x: r.minX * CGFloat(W), y: (1 - r.maxY) * CGFloat(H),
                        width: r.width * CGFloat(W), height: r.height * CGFloat(H)).integral
        guard let part = full.cropping(to: px), part.width > 4, part.height > 4 else { return nil }
        let sw = part.width * 4, sh = part.height * 4
        guard let ctx = CGContext(data: nil, width: sw, height: sh, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: sw, height: sh))
        return ctx.makeImage()
    }

    /// Busca en la banda inferior una lectura que sea solo números y devuelve
    /// un recorte con margen a su alrededor. Se salta la franja de vida/armadura
    /// (los "100" de abajo del todo) y se prefiere el contador con "/". El
    /// margen crece con el texto para que quepa cualquier arma ("9/45",
    /// "24 /∞", "120/300").
    private func findAmmo(_ pb: CVPixelBuffer) -> CGRect? {
        var boxes: [(CGRect, String)] = []
        let req = VNRecognizeTextRequest { r, _ in
            for o in ((r as? VNRecognizeTextRequest)?.results ?? []) {
                guard let s = o.topCandidates(1).first?.string else { continue }
                guard s.count <= 12, MatchDetector.isCount(s) else { continue }
                guard o.boundingBox.midY > 0.085 else { continue }
                boxes.append((o.boundingBox, s))
            }
        }
        req.recognitionLevel = .fast
        req.minimumTextHeight = 0.006
        req.regionOfInterest = CGRect(x: 0, y: 0, width: 1, height: 0.22)
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        let pick = boxes.first(where: { $0.1.contains("/") }) ?? boxes.first
        guard let first = pick?.0 else { return nil }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let dx = -max(0.015, first.width * 0.35)
        let dy = -max(0.012, first.height * 0.6)
        let r = first.insetBy(dx: dx, dy: dy).intersection(full)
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
