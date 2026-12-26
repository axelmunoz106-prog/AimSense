import Foundation
import Security

/// Constantes del bus que comparten la app y la extensión de difusión.
enum K {
    /// Grupo de aplicaciones: primero el que diga la firma (entitlements reales),
    /// luego los derivados del bundle id. Si la firma usa otro App ID, se encuentra.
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

    /// Grupos que el binario firmado lleva de verdad en sus entitlements.
    static func entitledGroups() -> [String] {
        guard let task = SecTaskCreateFromSelf(nil),
              let v = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil)
        else { return [] }
        return (v as? [String]) ?? []
    }

    private static func resolveGroup() -> String {
        let fixed = "group.com.tudominio.aimsense"
        for g in entitledGroups()
        where FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil {
            return g
        }
        let bid = Bundle.main.bundleIdentifier ?? ""
        var cands = [fixed]
        if bid.hasSuffix(".Broadcast") {
            cands.append("group." + String(bid.dropLast(".Broadcast".count)))
        }
        if !bid.isEmpty { cands.append("group." + bid) }
        cands.append(contentsOf: entitledGroups())
        for g in cands
        where FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil {
            return g
        }
        return fixed
    }
}
