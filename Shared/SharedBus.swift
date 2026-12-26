import Foundation
import CoreVideo
import Darwin

/// Cabecera del bus: qué slot está publicado, la secuencia (seqlock: impar
/// mientras se escribe, par cuando el frame está completo) y la marca de tiempo.
struct BusHeader {
    var slot: Int32 = 0
    var seq: UInt32 = 0
    var ts: Double = 0
    var writer: Int32 = 0
    /// 1 si el juego va apaisado (lo escribe la extensión con el frame orientado).
    var landscape: Int32 = 0
}

/// Memoria compartida entre la app y la extensión de difusión (mmap sobre un
/// archivo del App Group). Tres ranuras: el escritor nunca pisa la que el lector
/// está usando. El contador de secuencia descarta frames a medio escribir.
final class SharedBus {
    static let shared = SharedBus()

    let header: UnsafeMutablePointer<BusHeader>?
    private let base: UnsafeMutableRawPointer?
    private let fd: Int32

    private init() {
        var map: UnsafeMutableRawPointer?
        var hdr: UnsafeMutablePointer<BusHeader>?
        var file: Int32 = -1

        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: K.group) {
            let url = dir.appendingPathComponent(K.busFile)
            let f = open(url.path, O_RDWR | O_CREAT, 0o660)
            if f < 0 {
                Log.e("bus", "open \(url.path) → errno \(errno)")
            } else if ftruncate(f, off_t(K.busBytes)) != 0 {
                Log.e("bus", "ftruncate → errno \(errno)")
                close(f)
            } else if let m = mmap(nil, K.busBytes, PROT_READ | PROT_WRITE, MAP_SHARED, f, 0),
                      m != MAP_FAILED {
                map = m
                hdr = m.bindMemory(to: BusHeader.self, capacity: 1)
                file = f
                Log.i("bus", "mapa ok: \(K.busBytes) B en \(url.path) (grupo \(K.group))")
            } else {
                Log.e("bus", "mmap → errno \(errno)")
                close(f)
            }
        } else {
            Log.e("bus", "sin contenedor para \(K.group): mira el App Group del perfil")
        }
        base = map
        header = hdr
        fd = file
    }

    deinit {
        if let base { munmap(base, K.busBytes) }
        if fd >= 0 { close(fd) }
    }

    /// True mientras la extensión de difusión está publicando frames.
    var writerActive: Bool { (header?.pointee.writer ?? 0) != 0 }

    func setWriter(_ on: Bool) { header?.pointee.writer = on ? 1 : 0 }

    func setLandscape(_ on: Bool) { header?.pointee.landscape = on ? 1 : 0 }

    /// Bloque de bytes de un slot (BGRA, K.fbytes).
    func slot(_ i: Int) -> UnsafeRawPointer? {
        guard let base = self.base, i >= 0, i < K.slots else { return nil }
        return UnsafeRawPointer(base.advanced(by: K.headerSize + i * K.fbytes))
    }

    func mutableSlot(_ i: Int) -> UnsafeMutableRawPointer? {
        guard let base = self.base, i >= 0, i < K.slots else { return nil }
        return base.advanced(by: K.headerSize + i * K.fbytes)
    }

    // MARK: - Seqlock

    /// Abre la sección crítica de escritura: la secuencia queda impar.
    func beginWrite(slot i: Int) -> UnsafeMutableRawPointer? {
        guard let h = header, let p = mutableSlot(i) else { return nil }
        h.pointee.seq = h.pointee.seq &+ 1
        h.pointee.slot = Int32(i)
        return p
    }

    /// Cierra la sección crítica (secuencia par) y pone la marca de tiempo.
    func endWrite() {
        guard let h = header else { return }
        h.pointee.ts = CFAbsoluteTimeGetCurrent()
        h.pointee.seq = h.pointee.seq &+ 1
    }

    /// Copia el slot publicado si la secuencia no cambió durante la copia.
    func read(into dst: UnsafeMutableRawPointer, rowBytes: Int) -> Bool {
        guard let h = header else { return false }
        let s1 = h.pointee.seq
        guard s1 & 1 == 0 else { return false }          // se está escribiendo
        guard let src = slot(Int(h.pointee.slot)) else { return false }
        let row = K.fw * 4
        if rowBytes == row {
            memcpy(dst, src, K.fbytes)
        } else {
            for y in 0..<K.fh {
                memcpy(dst.advanced(by: y * rowBytes), src.advanced(by: y * row), row)
            }
        }
        return h.pointee.seq == s1
    }

    /// CVPixelBuffer de un bloque de bytes ya copiado (para la vista de depuración).
    func buffer(_ bytes: [UInt8]) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let a: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: K.fw, kCVPixelBufferHeightKey: K.fh]
        CVPixelBufferCreate(nil, K.fw, K.fh, kCVPixelFormatType_32BGRA, a as CFDictionary, &pb)
        if let out = pb {
            CVPixelBufferLockBaseAddress(out, [])
            bytes.withUnsafeBytes { memcpy(CVPixelBufferGetBaseAddress(out), $0.baseAddress, K.fbytes) }
            CVPixelBufferUnlockBaseAddress(out, [])
            return out
        }
        return fallbackBuffer()
    }

    /// Buffer de 1×1 por si falla la creación del grande.
    private func fallbackBuffer() -> CVPixelBuffer {
        var small: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1, 1, kCVPixelFormatType_32BGRA, nil, &small)
        guard let small else { fatalError("SharedBus: no se pudo crear el CVPixelBuffer") }
        return small
    }
}
