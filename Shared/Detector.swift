import UIKit
import Vision
import CoreML

struct Target { var box: CGRect; var score: Float; var vx: CGFloat = 0; var vy: CGFloat = 0
                var plate: Bool = false }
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
    /// Ancho de la pantalla en puntos, guardado para no tocar UIScreen desde el
    /// hilo del motor (bloqueaba el solver).
    private(set) var screenW: CGFloat = 390

    /// Último frame analizado y la cruz detectada en él (centro si no hay cruz).
    private(set) var lastFrame: CVPixelBuffer?
    private(set) var cross = CGPoint(x: 0.5, y: 0.5)

    private var frameCount = 0
    private var cachedCfg = ColorConfig()
    private var cfgAge = 999
    private var detectMs: Double = 0
    private var modelMisses = 0
    /// El modelo trae la salida "redness": un mapa de rojez por píxel en vez de
    /// cajas. Lo genera tools/make_head.py y el detector lo convierte en cajas.
    private var heatHead = false
    private var loggedPerson = false

    /// Zona central donde sí se buscan enemigos fuera de la ROI: deja fuera las
    /// esquinas del HUD (minimapa, marcador, munición, botones), donde hay rojos
    /// que no son enemigos y antes enganchaban el objetivo a 60°.
    private let wideMask = CGRect(x: 0.15, y: 0.15, width: 0.70, height: 0.65)

    /// Rejilla de luminancia del frame anterior para detectar movimiento.
    private var prevGrid: [Float] = []
    private let gridW = 40
    private let gridH = 24

    func refreshFov() {
        if Settings.shared.fovDeg > 0 {
            hFov = Settings.shared.fovDeg
        } else if let f = ContainerSens.hFov() {
            hFov = f
        }
        degPerPx = hFov / Double(K.fw)
        screenW = max(UIScreen.main.bounds.width, 1)
    }

    @discardableResult
    func load() -> Bool {
        guard let url = Bundle.main.url(forResource: "AimSenseHead", withExtension: "mlmodelc")
        else { return false }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: cfg),
              let vn = try? VNCoreMLModel(for: ml) else { return false }
        let outs = ml.modelDescription.outputDescriptionsByName
        heatHead = outs["redness"] != nil
        Log.i("det", "modelo cargado (salidas: \(outs.keys.sorted().joined(separator: ",")))\(heatHead ? " · cabezal de rojez" : "")")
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
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        let t0 = CFAbsoluteTimeGetCurrent()
        var found: [Target] = []

        if let model {
            found = modelTargets(model, pb: pb, roi: r)
            if found.isEmpty {
                // Si el modelo no ve nada (o el .mlmodelc no trae salidas
                // conocidas), el color hace de red de seguridad. Con el cabezal
                // de rojez se cae al color en el mismo frame.
                modelMisses += 1
                if modelMisses >= (heatHead ? 1 : 8) {
                    found = ColorDetector.find(pb, roi: r, config: colorConfig(pb, roi: r),
                                               minDelta: Int(RedBaseline.shared.threshold()))
                }
            } else {
                modelMisses = 0
            }
        } else {
            found = ColorDetector.find(pb, roi: r, config: colorConfig(pb, roi: r),
                                       minDelta: Int(RedBaseline.shared.threshold()))
        }

        // Barrido periférico a ~7,5 Hz: avisa de enemigos fuera de la zona
        // estrecha que se acercan a la mira. Solo dentro de la ventana central
        // (sin HUD) y sin duplicar cajas ya detectadas.
        if frameCount % 4 == 0 {
            let extra = ColorDetector.find(pb, roi: full, config: colorConfig(pb, roi: full),
                                           minDelta: Int(RedBaseline.shared.threshold()))
            for e in extra where wideMask.contains(CGPoint(x: e.box.midX, y: e.box.midY))
                && e.box.midY > 0.26
                && !found.contains(where: { $0.box.iou(e.box) > 0.3 }) {
                found.append(e)
            }
        }

        // Movimiento: blobs que cambian más que el resto del cuadro (enemigo que
        // corre aunque su color no destaque o salga con desenfoque de movimiento).
        for m in motionTargets(pb) where !found.contains(where: { $0.box.iou(m.box) > 0.3 }) {
            found.append(m)
        }

        // Seguimiento guiado por el objetivo fijado: alrededor de su posición
        // prevista se busca más fino y con umbrales más bajos, para no soltar al
        // enemigo que corre o sale con desenfoque de movimiento.
        if let t = Tracker.shared.current.target {
            let lead: CGFloat = 0.06
            let marginX = max(t.box.width * 0.5, 0.03)
            let marginY = max(t.box.height * 1.5, 0.03)
            let pred = t.box.insetBy(dx: -marginX, dy: -marginY)
                .offsetBy(dx: t.vx * lead, dy: t.vy * lead)
            // Vision normalizado (y arriba) → píxeles con y desde arriba.
            let roiPx = CGRect(x: pred.minX * w, y: (1 - pred.maxY) * h,
                               width: pred.width * w, height: pred.height * h)
                .intersection(full)
            if !roiPx.isNull, !roiPx.isEmpty, roiPx.width > 4, roiPx.height > 4 {
                let near = ColorDetector.find(pb, roi: roiPx, config: colorConfig(pb, roi: roiPx),
                                              minDelta: Int(RedBaseline.shared.threshold()),
                                              relaxed: true)
                for e in near where !found.contains(where: { $0.box.iou(e.box) > 0.3 }) {
                    found.append(e)
                }
            }
        }

        // Por debajo de 4 px de alto hace falta más confianza: mejor callar que mentir.
        found = found.filter { $0.box.height * CGFloat(K.fh) >= 4 || $0.score >= 0.6 }

        // Candidatos flojos (poca densidad de rojo) en cajas medianas: se exige
        // texto claro encima (la placa); si no, suele ser fondo rojo del mapa.
        found = found.filter {
            $0.score >= 0.75 || $0.box.height * CGFloat(K.fh) < 8 || hasNameAbove(pb, $0.box)
        }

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

        // Modelo entrenado de personas (Vision): busca figuras humanas, aunque su
        // ropa no sea roja o vayan de espaldas. Va después de los filtros de color
        // porque no depende de ellos; el tracker mantiene el objetivo entre tanto
        // (margen de 1,5 s extrapolando la velocidad).
        if frameCount % 2 == 0 {
            let people = personTargets(pb)
            if !people.isEmpty && !loggedPerson {
                loggedPerson = true
                Log.i("det", "persona detectada por Vision (x\(String(format: "%.2f", people[0].score)))")
            }
            for p in people where !found.contains(where: { $0.box.iou(p.box) > 0.3 }) {
                found.append(p)
            }
        }
        if !found.isEmpty { Diag.shared.hit() }

        // Marca de placa: si encima de la caja hay texto claro, es un enemigo de
        // verdad (no un rojo del mapa). Se calcula ya sobre pocas cajas.
        found = found.map { t in
            var c = t
            c.plate = hasNameAbove(pb, t.box)
            return c
        }

        Diag.shared.ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        detectMs += (Diag.shared.ms - detectMs) * 0.25
        lastFrame = pb
        cross = Crosshair.find(pb) ?? CGPoint(x: 0.5, y: 0.5)
        Tracker.shared.ingest(found, frameW: w, frameH: h)
    }

    /// Personas detectadas por el modelo entrenado de Vision
    /// (VNDetectHumanRectanglesRequest): cajas ya en coordenadas Vision.
    private func personTargets(_ pb: CVPixelBuffer) -> [Target] {
        let req = VNDetectHumanRectanglesRequest()
        req.upperBodyOnly = false
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        var out: [Target] = []
        for o in (req.results ?? []) {
            let box = o.boundingBox
            guard box.height * CGFloat(K.fh) >= 8 else { continue }
            // Fuera el propio personaje (abajo en el centro, ocupa media pantalla)
            // y la franja del HUD.
            guard box.height <= 0.36, box.minY >= 0.08 else { continue }
            guard wideMask.contains(CGPoint(x: box.midX, y: box.midY)) else { continue }
            out.append(Target(box: box, score: Float(min(0.95, 0.60 + o.confidence * 0.35))))
        }
        return out
    }

    /// Detecta movimiento comparando una rejilla de luminancia con la del frame
    /// anterior: las celdas que cambian mucho más que la media son un objeto que
    /// se mueve (enemigo corriendo). No depende del color.
    private func motionTargets(_ pb: CVPixelBuffer) -> [Target] {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return [] }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let cw = w / gridW, ch = h / gridH
        guard cw > 1, ch > 1 else { return [] }

        var grid = [Float](repeating: 0, count: gridW * gridH)
        for gy in 0..<gridH {
            let y0 = gy * ch
            for gx in 0..<gridW {
                let x0 = gx * cw
                var sum = 0, n = 0
                var y = y0
                while y < y0 + ch {
                    var x = x0
                    while x < x0 + cw {
                        let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                        sum += Int(p[0]) + Int(p[1]) + Int(p[2]); n += 3
                        x += 4
                    }
                    y += 4
                }
                grid[gy * gridW + gx] = Float(sum) / Float(max(1, n))
            }
        }
        defer { prevGrid = grid }
        guard prevGrid.count == grid.count else { return [] }

        var diff = [Float](repeating: 0, count: grid.count)
        var total: Float = 0
        for i in 0..<grid.count {
            let d = abs(grid[i] - prevGrid[i])
            diff[i] = d
            total += d
        }
        let meanDiff = total / Float(grid.count)
        // Con la cámara girando rápido cambia todo el cuadro: no es un enemigo.
        guard meanDiff > 0.8, meanDiff < 22 else { return [] }
        let thr = max(16.0, meanDiff * 3.2)

        var visited = [Bool](repeating: false, count: grid.count)
        var out: [Target] = []
        for i in 0..<grid.count where !visited[i] && diff[i] > thr {
            var stack = [i]
            visited[i] = true
            var minX = gridW, maxX = -1, minY = gridH, maxY = -1, count = 0
            while let j = stack.popLast() {
                let x = j % gridW, y = j / gridW
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                count += 1
                for dy in -1...1 {
                    for dx in -1...1 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < gridW, ny >= 0, ny < gridH else { continue }
                        let k = ny * gridW + nx
                        if !visited[k] && diff[k] > thr {
                            visited[k] = true
                            stack.append(k)
                        }
                    }
                }
            }
            guard count >= 3, count <= 160 else { continue }
            let px = CGFloat(minX * cw), py = CGFloat(minY * ch)
            let bw = CGFloat((maxX - minX + 1) * cw), bh = CGFloat((maxY - minY + 1) * ch)
            guard bw >= 8, bw <= 260, bh >= 6, bh <= 200 else { continue }
            // Visión: y arriba.
            let box = CGRect(x: px / CGFloat(w), y: 1 - (py + bh) / CGFloat(h),
                             width: bw / CGFloat(w), height: bh / CGFloat(h))
            guard wideMask.contains(CGPoint(x: box.midX, y: box.midY)), box.midY > 0.26 else { continue }
            // Score algo más alto que el color flojo para que no lo filtre el
            // control de "texto encima" (un enemigo corriendo sale borroso).
            out.append(Target(box: box, score: 0.78))
            if out.count >= 2 { break }
        }
        return out
    }

    /// Convierte el mapa de rojez del modelo (salida "redness", 360×640, 0..1)
    /// en cajas, igual que el barrido por color pero calculado por CoreML.
    private func heatTargets(_ arr: MLMultiArray, roi r: CGRect) -> [Target] {
        let W = K.fw, H = K.fh
        guard arr.count >= W * H else { return [] }
        let read: (Int) -> Float
        if arr.dataType == .float32 {
            let p = arr.dataPointer.bindMemory(to: Float.self, capacity: arr.count)
            read = { p[$0] }
        } else if arr.dataType == .double {
            let p = arr.dataPointer.bindMemory(to: Double.self, capacity: arr.count)
            read = { Float(p[$0]) }
        } else {
            return []
        }

        let step = 2
        var hits: [CGPoint] = []
        let x0 = max(0, Int(r.minX)), x1 = min(W, Int(r.maxX))
        let y0 = max(0, Int(r.minY)), y1 = min(H, Int(r.maxY))
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                if read(y * W + x) > 0.25 { hits.append(CGPoint(x: x, y: y)) }
                x += step
            }
            y += step
        }
        guard hits.count >= 2 else { return [] }

        var groups: [[CGPoint]] = []
        let reach = CGFloat(step) * 4
        for p in hits {
            if let i = groups.firstIndex(where: { g in
                g.contains { abs($0.x - p.x) < reach && abs($0.y - p.y) < reach } }) {
                groups[i].append(p)
            } else { groups.append([p]) }
        }
        var out: [Target] = []
        for g in groups {
            guard g.count >= 2 else { continue }
            let xs = g.map(\.x), ys = g.map(\.y)
            let bx = xs.min()!, by = ys.min()!
            let bw = xs.max()! - bx, bh = ys.max()! - by
            guard bw >= 3, bw <= 640, bh >= 1, bh <= 160 else { continue }
            guard CGFloat(bw) / CGFloat(max(bh, 1)) >= 1.2 else { continue }
            let denom = Float(max(1, (CGFloat(bw) / CGFloat(step) + 1) * (CGFloat(bh) / CGFloat(step) + 1)))
            let density = Float(g.count) / denom
            guard density >= 0.10 else { continue }
            let box = CGRect(x: CGFloat(bx) / CGFloat(W),
                             y: 1 - CGFloat(by + bh) / CGFloat(H),
                             width: CGFloat(bw) / CGFloat(W),
                             height: CGFloat(bh) / CGFloat(H))
            out.append(Target(box: box, score: min(0.96, 0.5 + density * 0.45)))
        }
        return out
    }

    /// Interpreta la salida del modelo. Si Vision da observaciones de objeto se
    /// usan tal cual; si es un export YOLO de ultralytics (salidas "confidence" y
    /// "coordinates" con NMS) se decodifican a mano.
    private func modelTargets(_ model: VNCoreMLModel, pb: CVPixelBuffer, roi r: CGRect) -> [Target] {
        let req = VNCoreMLRequest(model: model)
        req.imageCropAndScaleOption = .scaleFill
        // El mapa de rojez sale del cuadro completo; el ROI se aplica al leerlo.
        req.regionOfInterest = heatHead ? CGRect(x: 0, y: 0, width: 1, height: 1) : r
        req.preferBackgroundProcessing = false
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])

        var out: [Target] = []
        var feats: [String: MLMultiArray] = [:]
        for res in (req.results ?? []) {
            if let o = res as? VNRecognizedObjectObservation {
                guard o.confidence > Settings.shared.minScore else { continue }
                let b = o.boundingBox
                out.append(Target(box: CGRect(x: r.minX + b.minX * r.width,
                                              y: r.minY + b.minY * r.height,
                                              width: b.width * r.width,
                                              height: b.height * r.height),
                                  score: o.confidence))
            } else if let f = res as? VNCoreMLFeatureValueObservation,
                      let arr = f.featureValue.multiArrayValue {
                feats[f.featureName] = arr
            }
        }
        if heatHead, let arr = feats["redness"] {
            return heatTargets(arr, roi: r)
        }
        if out.isEmpty, let conf = feats["confidence"], let coords = feats["coordinates"] {
            out = decodeYOLO(conf, coords, roi: r)
        }
        return out
    }

    /// Salida YOLO con NMS: confidence [N] y coordinates [N,4] en xywh normalizado
    /// con origen arriba-izquierda. Se pasa a coordenadas Vision (abajo-izquierda).
    private func decodeYOLO(_ conf: MLMultiArray, _ coords: MLMultiArray, roi r: CGRect) -> [Target] {
        let n = conf.count
        guard n > 0, coords.count >= n * 4 else { return [] }
        let minScore = Settings.shared.minScore
        var out: [Target] = []
        for i in 0..<n {
            let c = Float(truncating: conf[i])
            guard c > minScore else { continue }
            let cx = Double(truncating: coords[i * 4])
            let cy = Double(truncating: coords[i * 4 + 1])
            let bw = Double(truncating: coords[i * 4 + 2])
            let bh = Double(truncating: coords[i * 4 + 3])
            guard bw > 0.002, bh > 0.001 else { continue }
            let x0 = cx - bw / 2
            let yTop = cy - bh / 2
            let box = CGRect(x: r.minX + CGFloat(x0) * r.width,
                             y: r.minY + CGFloat(1 - (yTop + bh)) * r.height,
                             width: CGFloat(bw) * r.width,
                             height: CGFloat(bh) * r.height)
            out.append(Target(box: box, score: c))
        }
        return out
    }

    /// true si justo encima de la caja hay píxeles claros (el texto de la placa).
    /// En caso de duda devuelve true: mejor un falso positivo que perder al enemigo.
    private func hasNameAbove(_ pb: CVPixelBuffer, _ box: CGRect) -> Bool {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return true }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        // Vision: y crece hacia arriba; "encima" es hacia maxY.
        let yTop = Int((1 - box.maxY) * CGFloat(h))
        let bandH = max(2, Int(box.height * CGFloat(h)))
        let x0 = max(0, Int(box.minX * CGFloat(w)))
        let x1 = min(w, Int(box.maxX * CGFloat(w)))
        var bright = 0, total = 0
        var y = max(0, yTop - bandH)
        while y < min(h, yTop) {
            var x = x0
            while x < x1 {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                let luma = (r + g + b) / 3
                let sat = max(r, max(g, b)) - min(r, min(g, b))
                // Texto claro, o rojo/azul vivo: las placas de nombre de CODM van
                // en el color del equipo, no siempre en blanco.
                if luma > 170 || (max(r, max(g, b)) > 150 && sat > 60) { bright += 1 }
                total += 1
                x += 1
            }
            y += 1
        }
        guard total > 0 else { return true }
        return Double(bright) / Double(total) > 0.04
    }
}
