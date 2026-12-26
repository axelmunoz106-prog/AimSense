import Foundation
import os

/// Registro persistente para ver qué falla, dónde y por qué. Cada línea lleva
/// hora, nivel y módulo. Se escribe en el contenedor del App Group (así lo ven
/// la app y la extensión) y se copia al log del sistema.
enum Log {
    private static let lock = NSLock()
    private static var mem: [String] = []
    private static let maxLines = 500
    private static let oslog = Logger(subsystem: "com.tudominio.aimsense", category: "aimsense")

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// Se resuelve una vez: containerURL se consultaba en cada línea escrita.
    static let fileURL: URL? = {
        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: K.group) {
            return dir.appendingPathComponent("aimsense.log")
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("aimsense.log")
    }()

    /// Cola serial para el archivo: sin ella dos escrituras concurrentes podían
    /// entrelazar líneas.
    private static let fileQ = DispatchQueue(label: "com.tudominio.aimsense.log")

    static func i(_ mod: String, _ msg: String) { write("·", mod, msg) }
    static func w(_ mod: String, _ msg: String) { write("!", mod, msg) }
    static func e(_ mod: String, _ msg: String) { write("X", mod, msg) }

    static var lines: [String] {
        lock.lock(); defer { lock.unlock() }
        return mem
    }

    static func clear() {
        lock.lock()
        mem = []
        lock.unlock()
        if let u = fileURL { try? Data().write(to: u) }
    }

    /// Vuelca al arrancar lo que ya haya en el archivo (incluido lo de la extensión).
    static func load() {
        guard let u = fileURL, let d = try? Data(contentsOf: u),
              let s = String(data: d, encoding: .utf8) else { return }
        let ls = s.split(separator: "\n").map(String.init)
        lock.lock()
        mem = Array(ls.suffix(maxLines))
        lock.unlock()
    }

    private static func write(_ level: String, _ mod: String, _ msg: String) {
        let line = "\(fmt.string(from: Date())) \(level) [\(mod)] \(msg)"
        oslog.log("\(line, privacy: .public)")

        lock.lock()
        mem.append(line)
        if mem.count > maxLines { mem.removeFirst(mem.count - maxLines) }
        let url = fileURL
        lock.unlock()

        guard let url else { return }
        fileQ.async {
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: Data((line + "\n").utf8))
            } else {
                try? Data((line + "\n").utf8).write(to: url)
            }
        }
    }
}
