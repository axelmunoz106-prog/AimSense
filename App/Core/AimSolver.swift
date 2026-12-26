import Foundation
import CoreGraphics
import UIKit

/// Convierte el objetivo del tracker en error angular y lo publica por los dos
/// canales: tono continuo (Seeker) y pulso háptico. Además alimenta el modelo de
/// retroceso mientras se dispara y guarda el último error para el contador.
final class AimSolver {
    static let shared = AimSolver()

    private(set) var lastErrDeg: Double = 99

    private init() {}

    func update(target: Target?, firing: Bool, strength: Double) {
        guard let t = target else {
            lastErrDeg = 99
            Seeker.shared.silence()
            return
        }

        let cross = Detector.shared.cross
        let b = t.box
        var dx = b.midX - cross.x
        var dy = b.midY - cross.y

        if firing {
            dx *= 1.15
            let start = FireDetector.shared.burstStart
            let elapsed = start > 0 ? CFAbsoluteTimeGetCurrent() - start : 0
            // El modelo de retroceso está en píxeles del frame; aquí se pasa a normalizado.
            dy += CGFloat(RecoilModel.shared.bias(bucketTime: elapsed, elapsed: elapsed)) / CGFloat(K.fh)
        }

        let err = hypot(dx, dy) * (CGFloat(Detector.shared.hFov) / max(b.width, 0.001))
        lastErrDeg = Double(err)
        FireDetector.shared.trackRecoil(anchorY: b.midY * CGFloat(K.fh))

        let n = Seeker.normalize(lastErrDeg)
        // El paneo se satura en el borde del FOV.
        let halfFov = max(CGFloat(Settings.shared.fovDp) * UIScreen.main.scale / CGFloat(K.fw), 0.01)
        Seeker.shared.update(norm: n, pan: Double(dx / halfFov), active: true)
        if n > 0.55 {
            let s = max(0.1, min(1.0, strength))
            Haptics.shared.pulse(Float(n * s))
        }
    }
}
