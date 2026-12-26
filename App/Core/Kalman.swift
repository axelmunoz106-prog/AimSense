struct Kalman1D {
    private var x: Double = 0, p: Double = 1
    private let r = 0.08

    /// q adaptativo: si la medida salta mucho respecto a la predicción (enemigo
    /// corriendo, cambio de lado) se confía más en la medida y se sigue el
    /// movimiento; si está quieto, se suaviza.
    mutating func step(_ z: Double, dt: Double) -> Double {
        let jump = abs(z - x)
        let q = 0.02 + min(0.30, jump * 2.0)
        p += q * max(dt, 0.001) * 60
        let k = p / (p + r)
        x += k * (z - x)
        p *= (1 - k)
        return x
    }
    mutating func reset(_ z: Double) { x = z; p = 1 }
}
