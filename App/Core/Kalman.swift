struct Kalman1D {
    private var x: Double = 0, p: Double = 1
    private let q = 0.02, r = 0.08

    mutating func step(_ z: Double, dt: Double) -> Double {
        p += q * max(dt, 0.001) * 60
        let k = p / (p + r)
        x += k * (z - x)
        p *= (1 - k)
        return x
    }
    mutating func reset(_ z: Double) { x = z; p = 1 }
}
