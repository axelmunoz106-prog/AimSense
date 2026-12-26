import Foundation

/// Aprende la deriva del retroceso por tipo de arma (según lo que dura la ráfaga)
/// y la devuelve para compensar mientras se dispara.
final class RecoilModel {
    static let shared = RecoilModel()
    private let key = "recoil"
    private var table: [String: Double] = [:]

    init() {
        table = (UserDefaults(suiteName: K.group)?.dictionary(forKey: key) as? [String: Double]) ?? [:]
    }

    /// Duración del burst en segundos → bucket de arma aproximado
    private func bucket(_ t: Double) -> String {
        t < 0.35 ? "smg" : t < 0.9 ? "ar" : "lmg"
    }

    func learn(bucketTime: Double, driftPx: Double) {
        let b = bucket(bucketTime)
        let prev = table[b] ?? 0
        table[b] = prev * 0.8 + driftPx * 0.2
        UserDefaults(suiteName: K.group)?.set(table, forKey: key)
    }

    func bias(bucketTime: Double, elapsed: Double) -> Double {
        let perSec = table[bucket(bucketTime)] ?? 6
        return min(perSec * elapsed, 40)
    }

    func reset() {
        table = [:]
        UserDefaults(suiteName: K.group)?.removeObject(forKey: key)
    }
}
