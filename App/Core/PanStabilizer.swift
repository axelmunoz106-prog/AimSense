import Foundation

/// Histéresis de paneo: el lado solo cambia si se sostiene 3 frames o si el
/// desplazamiento supera 1,5°. Durante el burst la dirección se congela.
final class PanStabilizer {
    private var side: Double = 0
    private var streak = 0
    private var frozen = false

    func lock(_ on: Bool) { frozen = on }

    func reset() {
        side = 0
        streak = 0
        frozen = false
    }

    func filter(_ raw: Double, jump: Bool = false) -> Double {
        if frozen { return side }
        let s = raw == 0 ? side : (raw > 0 ? 1 : -1)
        if jump, s != side {
            side = s
            streak = 0
            return side
        }
        if s != side {
            streak += 1
            if streak >= 3 { side = s; streak = 0 }
        } else { streak = 0 }
        return side
    }
}
