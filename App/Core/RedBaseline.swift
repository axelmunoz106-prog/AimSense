import Foundation
import CoreVideo
import CoreGraphics

/// Baseline adaptativo de rojez: mide el fondo de la escena (mediana y percentil
/// 90) y sube el umbral con él, para no llenar la pantalla de falsos positivos
/// en mapas rojos sin apagar la detección.
final class RedBaseline {
    static let shared = RedBaseline()

    /// Muestreo de la zona: mediana y percentil 90 de (r - max(g, b)).
    struct Sample { let median: Double; let p90: Double }

    private var med: Double = 45
    private var p90: Double = 45

    private init() {}

    /// Mediana y p90 de rojez en la zona, muestreada a paso 8.
    static func sample(_ pb: CVPixelBuffer, roi: CGRect) -> Sample {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return Sample(median: 0, p90: 0) }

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
        guard !vals.isEmpty else { return Sample(median: 0, p90: 0) }
        vals.sort()
        return Sample(median: Double(vals[vals.count / 2]),
                      p90: Double(vals[Int(Double(vals.count - 1) * 0.9)]))
    }

    func update(_ s: Sample) {
        med = med * 0.97 + s.median * 0.03
        p90 = p90 * 0.97 + s.p90 * 0.03
    }

    /// Umbral con el fondo de la escena: ni tan bajo que el mapa rojo llene de
    /// cajas, ni tan alto que apague a los enemigos.
    func threshold() -> Double { min(65, max(32, med * 1.25, p90 * 0.45)) }

    func reset() { med = 45; p90 = 45 }
}
