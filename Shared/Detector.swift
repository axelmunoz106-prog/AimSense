import UIKit
import Vision
import CoreML

struct Target { var box: CGRect; var score: Float; var vx: CGFloat = 0; var vy: CGFloat = 0 }
struct Snap { let target: Target?; let vel: CGVector }

enum DetectMode { case color, model }

final class Detector {
    static let shared = Detector()
    private var model: VNCoreMLModel?
    private var busy = false
    private let lock = NSLock()
    var modelReady: Bool { model != nil }
    var mode: DetectMode { model == nil ? .color : .model }

    /// FOV horizontal en grados y grados por píxel del frame.
    var hFov: Double = 80.0
    var degPerPx: Double = 80.0 / 640.0

    /// Último frame analizado y la cruz detectada en él (centro si no hay cruz).
    private(set) var lastFrame: CVPixelBuffer?
    private(set) var cross = CGPoint(x: 0.5, y: 0.5)

    private var frameCount = 0
    private var cachedCfg = ColorConfig()
    private var cfgAge = 999
    private var detectMs: Double = 0

    func refreshFov() {
        if let f = ContainerSens.hFov() { hFov = f }
        degPerPx = hFov / Double(K.fw)
    }

    @discardableResult
    func load() -> Bool {
        guard let url = Bundle.main.url(forResource: "AimSenseHead", withExtension: "mlmodelc")
        else { return false }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: cfg),
              let vn = try? VNCoreMLModel(for: ml) else { return false }
        model = vn
        return true
    }

    func roi(_ w: CGFloat, _ h: CGFloat) -> CGRect {
        // El FOV en puntos se pasa a píxeles del frame (el frame ya no es nativo).
        let perPoint = w / max(UIScreen.main.bounds.width, 1)
        let p = CGFloat(Settings.shared.fovDp) * perPoint
        let r = CGRect(x: (w - p * 2) / 2, y: (h - p * 2.6) / 2, width: p * 2, height: p * 2.6)
        // La ROI nunca puede salirse del frame: Vision la quiere dentro de [0, 1].
        let i = r.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return i.isNull || i.isEmpty ? CGRect(x: 0, y: 0, width: w, height: h) : i
    }

    /// Configuración de color vigente, con el baseline adaptativo de rojez
    /// aplicado (en un mapa rojo el fondo sube y el umbral sube con él).
    private func colorConfig(_ pb: CVPixelBuffer, roi: CGRect) -> ColorConfig {
        if cfgAge > 30 {
            cachedCfg = Settings.shared.colorConfig
            cfgAge = 0
        }
        cfgAge += 1
        if frameCount % 10 == 0 {
            RedBaseline.shared.update(RedBaseline.sample(pb, roi: roi))
        }
        let t = Int(RedBaseline.shared.threshold())
        cachedCfg.near.delta = max(cachedCfg.near.delta, t)
        cachedCfg.mid.delta = max(cachedCfg.mid.delta, t)
        cachedCfg.far.delta = max(cachedCfg.far.delta, t)
        return cachedCfg
    }

    func submit(_ pb: CVPixelBuffer) {
        lock.lock(); if busy { lock.unlock(); return }; busy = true; lock.unlock()
        defer { lock.lock(); busy = false; lock.unlock() }

        frameCount &+= 1
        let w = CGFloat(CVPixelBufferGetWidth(pb)), h = CGFloat(CVPixelBufferGetHeight(pb))
        let r = roi(w, h)
        let t0 = CFAbsoluteTimeGetCurrent()
        var found: [Target] = []

        if let model {
            let req = VNCoreMLRequest(model: model)
            req.imageCropAndScaleOption = .scaleFill
            req.regionOfInterest = r
            req.preferBackgroundProcessing = false
            try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
            found = ((req.results as? [VNRecognizedObjectObservation]) ?? []).compactMap { o in
                guard o.confidence > Settings.shared.minScore else { return nil }
                let b = o.boundingBox
                return Target(box: CGRect(x: r.minX + b.minX * r.width,
                                          y: r.minY + b.minY * r.height,
                                          width: b.width * r.width,
                                          height: b.height * r.height),
                              score: o.confidence)
            }
        } else {
            found = ColorDetector.find(pb, roi: r, config: colorConfig(pb, roi: r),
                                       minDelta: Int(RedBaseline.shared.threshold()))
        }

        // Por debajo de 4 px de alto hace falta más confianza: mejor callar que mentir.
        found = found.filter { $0.box.height * CGFloat(K.fh) >= 4 || $0.score >= 0.6 }

        // Persistencia: 3 de los últimos 5 frames en la misma zona. Con objetivo
        // fijado o disparando se pide menos (2 de 5) para no soltarlo ni tardar
        // en volver a engancharlo.
        let firing = FireDetector.shared.isFiring
        let locked = Tracker.shared.current.target != nil
        found = Persistence.shared.keep(found, need: (firing || locked) ? 2 : 3)

        // Confirmación por texto: una placa real tiene nombre. Solo se aplica a
        // cajas grandes (≥ 14 px de alto) sin objetivo fijado: a lo lejos el OCR
        // no lee y no puede descartar al enemigo. Como mucho dos OCR por frame y
        // solo si el detector va holgado. Al disparar se salta.
        if !found.isEmpty, Settings.shared.plateOCR, !firing, !locked, detectMs < 22 {
            let ranked = found.sorted { $0.score > $1.score }
            var kept: [Target] = []
            for (i, t) in ranked.enumerated() {
                let tall = t.box.height * CGFloat(K.fh) >= 14
                if i < 2, tall, !PlateText.shared.confirm(pb, t.box) { continue }
                kept.append(t)
            }
            found = kept
        }
        if !found.isEmpty { Diag.shared.hit() }

        Diag.shared.ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        detectMs += (Diag.shared.ms - detectMs) * 0.25
        lastFrame = pb
        cross = Crosshair.find(pb) ?? CGPoint(x: 0.5, y: 0.5)
        Tracker.shared.ingest(found, frameW: w, frameH: h)
    }
}
