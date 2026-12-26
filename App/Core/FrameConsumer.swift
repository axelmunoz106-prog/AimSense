import Foundation
import CoreVideo

/// Lado host del bus: comprueba la secuencia (seqlock), copia el frame a un pool
/// reciclado y lo entrega al pipeline. Si el frame cambió durante la copia, se
/// descarta en vez de procesar basura. Si el bus no publica (sin App Group o sin
/// permiso de escritura de la extensión), cae al respaldo TCP.
final class FrameConsumer {
    static let shared = FrameConsumer()

    private var pool: [CVPixelBuffer] = []
    private var cursor = 0
    private var lastSeq: UInt32 = .max
    private var logged = false
    private var drops = 0
    private var lastDropLog: CFAbsoluteTime = 0
    private var emptySince: CFAbsoluteTime = 0
    private var usingTCP = false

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
        // Sin App Group (firma de terceros): se leen los frames por loopback TCP.
        guard let h = SharedBus.shared.header else {
            LoopbackClient.shared.start()
            return LoopbackClient.shared.next()
        }
        if let pb = busFrame(h) {
            emptySince = 0
            return pb
        }
        // El bus existe pero puede que la extensión no pueda escribirlo: tras
        // 1,5 s sin frames se prueba el respaldo TCP.
        if !logged && !usingTCP {
            let now = CFAbsoluteTimeGetCurrent()
            if emptySince == 0 { emptySince = now }
            if now - emptySince > 1.5 {
                usingTCP = true
                Log.w("bus", "el bus no publica: se usa el respaldo TCP")
                LoopbackClient.shared.start()
            }
        }
        if usingTCP { return LoopbackClient.shared.next() }
        return nil
    }

    private func busFrame(_ h: UnsafeMutablePointer<BusHeader>) -> CVPixelBuffer? {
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
        emptySince = 0
        usingTCP = false
    }
}
