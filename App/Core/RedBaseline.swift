import Foundation
import CoreVideo
import CoreGraphics

/// Baseline adaptativo de rojez: en un mapa con mucho rojo el fondo sube, y el
/// umbral sube con él en vez de llenar la pantalla de falsos positivos.
final class RedBaseline {
    static let shared = RedBaseline()

    private var med: Double = 45

    private init() {}

    /// Mediana de rojez (r - max(g, b)) de la zona, muestreada a paso 8.
    static func sample(_ pb: CVPixelBuffer, roi: CGRect) -> Double {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return 0 }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        var vals: [Int] = []
        var y = max(0, Int(roi.minY))
        let yMax = min(h, Int(roi.maxY))
        while y < yMax {
            var x = max(0, Int(roi.minX))
            let xMax = min(w, Int(roi.maxX))
            while x < xMax {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                vals.append(Int(p[2]) - max(Int(p[1]), Int(p[0])))
                x += 8
            }
            y += 8
        }
        guard !vals.isEmpty else { return 0 }
        vals.sort()
        return Double(vals[vals.count / 2])
    }

    func update(_ sample: Double) { med = med * 0.97 + sample * 0.03 }

    func threshold() -> Double { min(65, max(32, med * 1.25)) }

    func reset() { med = 45 }
}
