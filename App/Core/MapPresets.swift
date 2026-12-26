import Foundation

/// Presets por mapa: el hash de la región del minimapa identifica el mapa y
/// guarda los umbrales que hayas dejado. Tres partidas y cada mapa queda
/// calibrado.
final class MapPresets {
    static let shared = MapPresets()

    private let defaults = UserDefaults(suiteName: K.group) ?? .standard

    private init() {}

    func key(_ hash: UInt32) -> String { "mappreset-\(hash)" }

    func load(_ hash: UInt32) -> ColorConfig? {
        guard let data = defaults.data(forKey: key(hash)) else { return nil }
        return try? JSONDecoder().decode(ColorConfig.self, from: data)
    }

    func save(_ c: ColorConfig, _ hash: UInt32) {
        guard let data = try? JSONEncoder().encode(c) else { return }
        defaults.set(data, forKey: key(hash))
    }

    func reset(_ hash: UInt32) {
        defaults.removeObject(forKey: key(hash))
    }
}
