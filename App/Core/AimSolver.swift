import Foundation
import CoreGraphics
import UIKit

/// Convierte el objetivo del tracker en error angular y lo publica por los dos
/// canales: tono continuo (Seeker) y pulso háptico. Además alimenta el modelo de
/// retroceso mientras se dispara y guarda el último error para el contador.
final class AimSolver {
    static let shared = AimSolver()

    private(set) var lastErrDeg: Double = 99

    private let pan = PanStabilizer()
    private var lastPan: Double = 0
    private var hadTarget = false
    private var lastLog: CFAbsoluteTime = 0
    private var wasPulsing = false

    private init() {}

    /// Prueba de los canales de salida sin detector: barre el error de lejos a
    /// encima y vuelta. Debe oírse el tono subir y llegar los pulsos al final.
    func probe() {
        let steps = 90                     // 3 s a 30 Hz
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let n = i <= steps / 2 ? u * 2 : (1 - u) * 2
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) / 30.0) {
                Seeker.shared.update(norm: n, pan: 0, active: true)
                if n > 0.55 {
                    Feedback.shared.pulse(Float(n) * Float(Settings.shared.strength))
                }
                if i == steps { Seeker.shared.silence() }
            }
        }
        Log.i("solve", "prueba de canal lanzada")
    }

    func update(target: Target?, firing: Bool, strength: Double) {
        // Aprovecha para ver si CODM tiene el puente abierto (dylib AimTouch).
        TouchInjector.shared.refresh()
        guard let t = target else {
            if hadTarget { hadTarget = false; Log.i("solve", "objetivo perdido") }
            lastErrDeg = 99
            pan.reset()
            lastPan = 0
            wasPulsing = false
            TouchInjector.shared.cancel()
            Seeker.shared.silence()
            return
        }
        if !hadTarget { hadTarget = true; Log.i("solve", "objetivo fijado") }

        let cross = Detector.shared.cross
        let b = t.box
        // Auto apuntado con predicción: se guía al punto donde va a estar el
        // enemigo dentro del tiempo de vuelo (latencia + adelanto), en el mismo
        // espacio de detección del head. El adelanto se limita a poco más del
        // tamaño del objetivo para que un salto de velocidad no dispare la mira.
        let predict = Settings.shared.predictAim ? Settings.shared.predictMs / 1000.0 : 0
        let horizon = Latency.median + 0.02 + predict
        var ax = b.midX + t.vx * CGFloat(horizon)
        var ay = b.midY + t.vy * CGFloat(horizon)
        let maxShift = max(b.width, b.height) * 1.2
        let sx = ax - b.midX, sy = ay - b.midY
        let mag = hypot(sx, sy)
        if mag > maxShift, mag > 0 {
            ax = b.midX + sx / mag * maxShift
            ay = b.midY + sy / mag * maxShift
        }
        var dx = ax - cross.x
        var dy = ay - cross.y

        // Retroceso aprendido mientras se dispara.
        if firing {
            dx *= 1.15
            let start = FireDetector.shared.burstStart
            let elapsed = start > 0 ? CFAbsoluteTimeGetCurrent() - start : 0
            dy += CGFloat(RecoilModel.shared.bias(bucketTime: elapsed, elapsed: elapsed)) / CGFloat(K.fh)
        }

        // Con mira telescópica el FOV cae a ~20° y la amplitud baja un 40 %.
        let scope = ScopeDetector.shared.update(Detector.shared.lastFrame)
        let hFov = scope ? 20.0 : Detector.shared.hFov

        let err = hypot(dx * CGFloat(hFov),
                        dy * CGFloat(hFov) * CGFloat(K.fh) / CGFloat(K.fw))
        lastErrDeg = Double(err)
        Diag.shared.noteError(lastErrDeg)
        FireDetector.shared.trackRecoil(anchorY: b.midY * CGFloat(K.fh))

        // Por debajo de 5 px de alto: menos amplitud (mejor callar que mentir).
        // En burst el margen se ensancha (×1,5): los tiros 2 y 3 siguen contando.
        var dead = Settings.shared.deadZoneDeg
        if firing { dead *= 1.5 }

        // Mover la mira de verdad: fuera de la zona muerta se inyecta un
        // arrastre hacia el enemigo (grados → puntos con la sensibilidad del
        // juego), con tope por frame para que el giro no sea un salto. Al
        // disparar se empuja más fuerte y la zona muerta no se ensancha: el
        // retroceso y el blanco en movimiento piden respuesta inmediata.
        let push = firing ? 1.6 : 1.0
        let gate = firing ? Settings.shared.deadZoneDeg : dead
        if Settings.shared.moveAim, lastErrDeg > gate {
            let gain = Settings.shared.aimGain * push
            let maxPt = Settings.shared.aimMaxPt * (firing ? 1.3 : 1.0)
            var px = Double(dx) * hFov * gain
            var py = Double(dy) * hFov * Double(K.fh) / Double(K.fw) * gain
            let m = hypot(px, py)
            if m > maxPt, m > 0 { px *= maxPt / m; py *= maxPt / m }
            TouchInjector.shared.drag(dxPt: px, dyPt: py)
        }
        // El alcance del canal crece con el FOV: con 80° son ~26°, no 16°, para
        // que el tono y los pulsos se noten también cuando el objetivo está a un
        // lado de la mira y no justo debajo.
        let range = max(16.0, hFov * 0.32)
        var n = Seeker.normalize(lastErrDeg, dead: dead, range: range)
        if scope { n *= 0.6 }
        if b.height * CGFloat(K.fh) < 5 { n *= 0.7 }
        if CFAbsoluteTimeGetCurrent() - lastLog > 3 {
            lastLog = CFAbsoluteTimeGetCurrent()
            Log.i("solve", String(format: "objetivo: error %.1f°, n %.2f, zona %.1f°",
                                  lastErrDeg, n, dead))
        }

        // Paneo con histéresis: el lado cambia a los 3 frames o si el error supera
        // 1,5°, y durante el burst se congela. El cambio se avisa con dos pulsos.
        let halfFov = max(CGFloat(Settings.shared.fovDp) / max(Detector.shared.screenW, 1), 0.01)
        pan.lock(firing)
        let out = pan.filter(Double(dx / halfFov), jump: lastErrDeg > 1.5)
        if out != lastPan, lastPan != 0 { Feedback.shared.doublePulse() }
        lastPan = out

        Seeker.shared.update(norm: n, pan: out, active: true)
        let pulsing = n > 0.55
        if pulsing && !wasPulsing { Feedback.shared.onTarget() }
        wasPulsing = pulsing
        if n > 0.40 {
            let s = max(0.1, min(1.0, strength))
            Feedback.shared.pulse(Float(min(1.0, 0.35 + n * s)))
        }
    }
}
