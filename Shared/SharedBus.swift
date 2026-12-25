import Foundation
import CoreVideo
import Darwin

/// Cabecera del bus: qué slot está publicado y en qué momento.
struct BusHeader {
    var slot: Int32 = 0
    var seq: UInt32 = 0
    var ts: Double = 0
    var writer: Int32 = 0
}

/// Memoria compartida entre la app y la extensión de difusión (mmap sobre un
/// archivo del App Group). La extensión deja ahí cada frame y la app lo lee.
final class SharedBus {
    static let shared = SharedBus()

    let header: UnsafeMutablePointer<BusHeader>?
    private let base: UnsafeMutableRawPointer?
    private let fd: Int32

    private init() {
        var map: UnsafeMutableRawPointer?
        var hdr: UnsafeMutablePointer<BusHeader>?
        var file: Int32 = -1

        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: K.appGroup) {
            let url = dir.appendingPathComponent(K.busFile)
            let f = open(url.path, O_RDWR | O_CREAT, 0o660)
            if f >= 0, ftruncate(f, off_t(K.busBytes)) == 0,
               let m = mmap(nil, K.busBytes, PROT_READ | PROT_WRITE, MAP_SHARED, f, 0),
               m != MAP_FAILED {
                map = m
                hdr = m.bindMemory(to: BusHeader.self, capacity: 1)
                file = f
            } else if f >= 0 {
                close(f)
            }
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

    /// Bloque de bytes de un slot (BGRA, K.fbytes).
    func slot(_ i: Int) -> UnsafeRawPointer? {
        guard let base = self.base, i >= 0, i < K.slots else { return nil }
        return UnsafeRawPointer(base.advanced(by: K.headerSize + i * K.fbytes))
    }

    func mutableSlot(_ i: Int) -> UnsafeMutableRawPointer? {
        guard let base = self.base, i >= 0, i < K.slots else { return nil }
        return base.advanced(by: K.headerSize + i * K.fbytes)
    }

    /// Publica un slot ya escrito para que lo lea la app.
    func publish(slot i: Int) {
        guard let h = header else { return }
        h.pointee.slot = Int32(i)
        h.pointee.ts = CFAbsoluteTimeGetCurrent()
        h.pointee.seq = h.pointee.seq &+ 1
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
        return small ?? CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &small) == kCVReturnSuccess ? small! : small!
    }
}
