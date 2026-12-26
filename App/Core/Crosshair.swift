import CoreVideo
import CoreGraphics

enum Crosshair {
    /// Centroide de píxeles de alto contraste en el centro. Devuelve nil si no hay cruz clara.
    static func find(_ pb: CVPixelBuffer) -> CGPoint? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let cx = w / 2, cy = h / 2, half = 55
        var sx = 0, sy = 0, n = 0

        var y = max(0, cy - half)
        while y < min(h, cy + half) {
            var x = max(0, cx - half)
            while x < min(w, cx + half) {
                let p = base.advanced(by: y * rb + x * 4).assumingMemoryBound(to: UInt8.self)
                let c = (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3
                let q = base.advanced(by: y * rb + (x + 2) * 4).assumingMemoryBound(to: UInt8.self)
                let c2 = (Int(q[0]) + Int(q[1]) + Int(q[2])) / 3
                if abs(c - c2) > 55 { sx += x; sy += y; n += 1 }
                x += 2
            }
            y += 2
        }
        guard n >= 8 else { return nil }
        return CGPoint(x: CGFloat(sx) / CGFloat(n) / CGFloat(w),
                       y: 1 - CGFloat(sy) / CGFloat(n) / CGFloat(h))
    }
}
