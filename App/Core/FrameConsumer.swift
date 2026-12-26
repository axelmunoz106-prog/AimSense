import Foundation
import CoreVideo

/// Lado host del bus: comprueba la secuencia (seqlock), copia el frame a un pool
/// reciclado y lo entrega al pipeline. Si el frame cambió durante la copia, se
/// descarta en vez de procesar basura. Sin App Group, lee por loopback.
final class FrameConsumer {
    static let shared = FrameConsumer()

    private var pool: [CVPixelBuffer] = []
    private var cursor = 0
    private var lastSeq: UInt32 = .max
    private var logged = false
    private var drops = 0
    private var lastDropLog: CFAbsoluteTime = 0

    private init() {
        for _ in 0..<2 {
            var pb: CVPixelBuffer?
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: K.fw,
                kCVPixelBufferHeightKey: K.fh,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
            ]
            CVPixelBufferCreate(kCFAllocatorDefault, K.fw, K.fh, kCVPixelFormatType_32BGRA,
                                attrs as CFDictionary, &pb)
            if let pb = pb { pool.append(pb) }
        }
    }

    /// Siguiente frame íntegro, o nil si no hay uno nuevo.
    func next() -> CVPixelBuffer? {
        // Sin App Group (firma de terceros): se leen los frames por loopback.
        guard let h = SharedBus.shared.header else {
            LoopbackClient.shared.start()
            return LoopbackClient.shared.next()
        }
        let s = h.pointee.seq
        guard s & 1 == 0, s != lastSeq, !pool.isEmpty else { return nil }

        let pb = pool[cursor % pool.count]
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let dst = CVPixelBufferGetBaseAddress(pb) else { return nil }
        guard SharedBus.shared.read(into: dst, rowBytes: CVPixelBufferGetBytesPerRow(pb)) else {
            drops += 1
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastDropLog > 5 {
                lastDropLog = now
                Log.w("bus", "frame descartado por secuencia (\(drops) en total)")
                drops = 0
            }
            return nil
        }
        lastSeq = s
        cursor += 1
        if !logged {
            logged = true
            Log.i("bus", "primer frame recibido (\(K.fw)×\(K.fh))")
        }
        return pb
    }

    func reset() {
        lastSeq = .max
        logged = false
    }
}
