import Foundation

/// Constantes del bus que comparten la app y la extensión de difusión.
enum K {
    static let appGroup = "group.com.tudominio.aimsense"

    /// Tamaño al que se encaja cada frame de la difusión (el juego va en horizontal).
    static let fw = 960
    static let fh = 540
    static let fbytes = fw * fh * 4
    static let slots = 3
    static let headerSize = 4096
    static let busBytes = headerSize + slots * fbytes
    static let busFile = "bus.bin"
}
