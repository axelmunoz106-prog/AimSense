import Foundation

/// Constantes del bus que comparten la app y la extensión de difusión.
enum K {
    static let group = "group.com.tudominio.aimsense"

    /// Tamaño al que se encaja cada frame de la difusión: 640 px basta para ver
    /// una placa de nombre y 30 fps basta para que el Kalman interpole.
    static let fw = 640
    static let fh = 360
    static let fbytes = fw * fh * 4
    static let slots = 3
    static let headerSize = 4096
    static let busBytes = headerSize + slots * fbytes
    static let busFile = "bus.bin"
}
