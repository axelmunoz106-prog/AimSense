import Foundation

enum ContainerSens {
    /// Lee sensibilidad del contenedor de CODM. nil si no hay acceso.
    static func hFov() -> Double? {
        let base = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: base,
                includingPropertiesForKeys: nil) else { return nil }
        for d in dirs {
            let prefs = d.appendingPathComponent("Library/Preferences")
            guard let files = try? FileManager.default.contentsOfDirectory(at: prefs,
                    includingPropertiesForKeys: nil) else { continue }
            for f in files where f.lastPathComponent.contains("callofduty") {
                guard let data = try? Data(contentsOf: f) else { continue }
                guard let any = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                      let pl = any as? [String: Any] else { continue }
                let vals = pl.filter { $0.key.lowercased().contains("sensitiv") }
                    .compactMap { ($0.value as? NSNumber)?.doubleValue }
                guard !vals.isEmpty else { continue }
                let avg = vals.reduce(0, +) / Double(vals.count)
                return 80.0 * (0.6 + avg * 0.8)      // 48° a 112°
            }
        }
        return nil
    }
}
