import ReplayKit
import CoreImage
import CoreMedia
import CoreVideo
import UIKit

/// Extensión de difusión: recibe los frames de la pantalla, los orienta, los
/// encaja en 640×360 (y descarta uno de cada dos: 30 fps bastan) y los publica
/// en el bus con seqlock.
final class SampleHandler: RPBroadcastSampleHandler {

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var frame: CVPixelBuffer?
    private var lastWrite: CFTimeInterval = 0
    private var slot = -1
    private var loggedFirst = false
    private var loggedNoBus = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        SharedBus.shared.setWriter(true)
        if SharedBus.shared.header == nil {
            LoopbackServer.shared.start()
        }
        Log.i("ext", "difusión iniciada (bus \(SharedBus.shared.header != nil ? "ok" : "tcp loopback"))")
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {}

    override func broadcastFinished() {
        SharedBus.shared.setWriter(false)
        LoopbackServer.shared.stop()
        Log.i("ext", "difusión terminada")
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        guard let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // 1 de cada 2 frames: a la app le bastan 30 fps. El umbral va algo por
        // debajo de 33 ms para que el jitter del sistema no tire la mitad.
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastWrite >= 0.030 else { return }
        lastWrite = now

        guard let dst = target() else { return }

        var img = CIImage(cvPixelBuffer: image).oriented(Self.orientation(of: sampleBuffer))
        let w = img.extent.width, h = img.extent.height
        guard w > 0, h > 0 else { return }
        // La orientación ya aplicada dice si el juego va apaisado: es la señal
        // "horizontal" de la detección de partida (bus y respaldo TCP).
        SharedBus.shared.setLandscape(w > h)
        LoopbackServer.shared.setLandscape(w > h)

        // Encaje tipo "aspect fill": se escala y se centra el recorte.
        let scale = max(CGFloat(K.fw) / w, CGFloat(K.fh) / h)
        img = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        img = img.transformed(by: CGAffineTransform(translationX: (CGFloat(K.fw) - img.extent.width) / 2,
                                                     y: (CGFloat(K.fh) - img.extent.height) / 2))
        ciContext.render(img, to: dst,
                         bounds: CGRect(x: 0, y: 0, width: K.fw, height: K.fh),
                         colorSpace: colorSpace)

        copy(dst)
    }

    private func target() -> CVPixelBuffer? {
        if let frame { return frame }
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: K.fw,
            kCVPixelBufferHeightKey: K.fh,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, K.fw, K.fh, kCVPixelFormatType_32BGRA,
                            attrs as CFDictionary, &pb)
        frame = pb
        return pb
    }

    /// Copia el frame al bus dentro de la sección crítica y lo cierra (seqlock).
    /// Sin bus (sin App Group) lo manda por loopback a la app.
    private func copy(_ pb: CVPixelBuffer) {
        slot = (slot + 1) % K.slots
        guard let dst = SharedBus.shared.beginWrite(slot: slot) else {
            if !loggedNoBus {
                loggedNoBus = true
                Log.i("ext", "sin bus: se envía por tcp loopback")
            }
            LoopbackServer.shared.send(pb)
            return
        }
        if !loggedFirst {
            loggedFirst = true
            Log.i("ext", "primer frame publicado (\(K.fw)×\(K.fh))")
        }

        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        if let src = CVPixelBufferGetBaseAddress(pb) {
            let row = K.fw * 4
            let rb = CVPixelBufferGetBytesPerRow(pb)
            if rb == row {
                memcpy(dst, src, K.fbytes)
            } else {
                for y in 0..<K.fh {
                    memcpy(dst.advanced(by: y * row), src.advanced(by: y * rb), row)
                }
            }
        }
        SharedBus.shared.endWrite()
    }

    private static func orientation(of sb: CMSampleBuffer) -> CGImagePropertyOrientation {
        let raw = (CMGetAttachment(sb, key: RPVideoSampleOrientationKey as CFString,
                                   attachmentModeOut: nil) as? NSNumber)?.uint32Value
        guard let raw = raw, let o = CGImagePropertyOrientation(rawValue: raw) else { return .up }
        return o
    }
}
