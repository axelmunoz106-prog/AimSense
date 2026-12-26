import Foundation

/// Mediana de la latencia medida (en segundos) para el adelanto por velocidad.
enum Latency {
    private static let lock = NSLock()
    private static var samples: [Double] = []

    static func push(_ ms: Double) {
        lock.lock()
        samples.append(ms)
        if samples.count > 30 { samples.removeFirst() }
        lock.unlock()
    }

    static var median: Double {
        lock.lock(); defer { lock.unlock() }
        guard !samples.isEmpty else { return 0.025 }   // sin datos: 25 ms
        return samples.sorted()[max(0, samples.count / 2)] / 1000
    }

    static func reset() {
        lock.lock(); samples = []; lock.unlock()
    }
}
