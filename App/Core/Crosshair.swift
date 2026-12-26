import CoreVideo
import CoreGraphics

enum Crosshair {
    /// Centroide de píxeles de alto contraste alrededor del centro exacto. Si el
    /// racimo se aleja más de 14 px, lo que se ve son enemigos o efectos y no la
    /// cruz: se devuelve nil y el pipeline usa el centro geométrico.
    static func find(_ pb: CVPixelBuffer) -> CGPoint? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let cx = w / 2, cy = h / 2, half = 24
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
        let fx = CGFloat(sx) / CGFloat(n) / CGFloat(w)
        let fy = 1 - CGFloat(sy) / CGFloat(n) / CGFloat(h)
        guard abs(fx - 0.5) * CGFloat(w) < 14, abs((1 - fy) - 0.5) * CGFloat(h) < 14 else { return nil }
        return CGPoint(x: fx, y: fy)
    }
}
