import Foundation
import CoreVideo
import CoreGraphics

enum ColorTuner {
    /// Propone rMin y delta a partir del percentil de "rojez" de la zona.
    static func propose(_ pb: CVPixelBuffer, roi: CGRect, band: inout BandConfig) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }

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
                x += 4
            }
            y += 4
        }
        guard vals.count > 50 else { return }
        vals.sort()
        let p95 = vals[Int(Double(vals.count) * 0.95)]
        let p99 = vals[Int(Double(vals.count) * 0.99)]
        band.delta = max(35, Int(Double(p95) * 0.55))
        band.rMin  = max(100, min(160, 255 - p99))
        band.delta = min(band.delta, 95)
    }

    static func inferBand(boxHeightPx: Int) -> String {
        if boxHeightPx <= 6 { return "lejos" }
        if boxHeightPx <= 12 { return "media" }
        return "cerca"
    }
}
