import Foundation

/// Constantes del bus que comparten la app y la extensión de difusión.
enum K {
    /// Grupo de aplicaciones. Se busca entre el fijo y los derivados del bundle
    /// id: si la firma usa otro App ID, el contenedor se encuentra igualmente.
    static let group = resolveGroup()

    /// Tamaño al que se encaja cada frame de la difusión: 640 px basta para ver
    /// una placa de nombre y 30 fps basta para que el Kalman interpole.
    static let fw = 640
    static let fh = 360
    static let fbytes = fw * fh * 4
    static let slots = 3
    static let headerSize = 4096
    static let busBytes = headerSize + slots * fbytes
    static let busFile = "bus.bin"

    private static func resolveGroup() -> String {
        let fixed = "group.com.tudominio.aimsense"
        let bid = Bundle.main.bundleIdentifier ?? ""
        var cands = [fixed]
        if bid.hasSuffix(".Broadcast") {
            cands.append("group." + String(bid.dropLast(".Broadcast".count)))
        }
        if !bid.isEmpty { cands.append("group." + bid) }
        for c in cands where FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: c) != nil {
            return c
        }
        return fixed
    }
}
