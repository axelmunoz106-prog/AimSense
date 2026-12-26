import Foundation
import CoreVideo

/// Detecta la mira telescópica por la viñeta oscura de los bordes. Con scope el
/// FOV cae a ~20°: usar la escala de cadera hace que el sistema mienta en el
/// momento en que más precisión hace falta.
final class ScopeDetector {
    static let shared = ScopeDetector()

    private var on = false
    private var since: CFAbsoluteTime = 0

    private init() {}

    var isOn: Bool { on }

    @discardableResult
    func update(_ pb: CVPixelBuffer?) -> Bool {
        guard let pb = pb else { return on }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return on }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let border = luma(base, rb, w, h, CGRect(x: 0.05, y: 0.02, width: 0.90, height: 0.10))
        let center = luma(base, rb, w, h, CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30))

        let want = center > 25 && border < center * 0.5
        if want != on, CFAbsoluteTimeGetCurrent() - since > 0.4 {
            on = want
            since = CFAbsoluteTimeGetCurrent()
        }
        return on
    }

    func reset() { on = false; since = 0 }

    private func luma(_ base: UnsafeMutableRawPointer, _ rb: Int, _ w: Int, _ h: Int,
                      _ r: CGRect) -> Double {
        var sum = 0.0, n = 0.0
        var y = max(0, Int(r.minY * CGFloat(h)))
        let yMax = min(h, Int(r.maxY * CGFloat(h)))
        while y < yMax {
            var x = max(0, Int(r.minX * CGFloat(w)))
            let xMax = min(w, Int(r.maxX * CGFloat(w)))
            while x < xMax {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                sum += Double(Int(p[0]) + Int(p[1]) + Int(p[2])) / 3.0
                n += 1
                x += 6
            }
            y += 6
        }
        return n > 0 ? sum / n : 0
    }
}
