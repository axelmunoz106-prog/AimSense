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
        let p = CGFloat(Settings.shared.fovDp) * UIScreen.main.scale
        let r = CGRect(x: (w - p * 2) / 2, y: (h - p * 2.6) / 2, width: p * 2, height: p * 2.6)
        // La ROI nunca puede salirse del frame: Vision la quiere dentro de [0, 1].
        let i = r.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return i.isNull || i.isEmpty ? CGRect(x: 0, y: 0, width: w, height: h) : i
    }

    func submit(_ pb: CVPixelBuffer) {
        lock.lock(); if busy { lock.unlock(); return }; busy = true; lock.unlock()
        defer { lock.lock(); busy = false; lock.unlock() }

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
            found = ColorDetector.find(pb, roi: r, config: Settings.shared.colorConfig)
        }
        Diag.shared.ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        lastFrame = pb
        cross = Crosshair.find(pb) ?? CGPoint(x: 0.5, y: 0.5)
        Tracker.shared.ingest(found, frameW: w, frameH: h)
    }
}
