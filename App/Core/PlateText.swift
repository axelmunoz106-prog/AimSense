import Vision
import CoreVideo
import CoreGraphics

/// Confirmación por texto: una placa real tiene nombre; un skin rojo, no.
/// Pasa OCR solo a los candidatos y descarta los que no den texto en 2 intentos.
/// El resultado de cada caja se guarda 0,4 s: no se repite OCR 30 veces por segundo.
final class PlateText {
    static let shared = PlateText()

    private var misses: [String: Int] = [:]
    private var okCache: [String: CFAbsoluteTime] = [:]
    private var missCache: [String: CFAbsoluteTime] = [:]
    private let ttl: CFAbsoluteTime = 0.4

    private init() {}

    func reset() {
        misses = [:]
        okCache = [:]
        missCache = [:]
    }

    func confirm(_ pb: CVPixelBuffer, _ box: CGRect) -> Bool {
        let k = key(box)
        let now = CFAbsoluteTimeGetCurrent()

        if let t = okCache[k], now - t < ttl { return true }
        if let t = missCache[k], now - t < ttl { return (misses[k] ?? 0) < 3 }

        if hasText(pb, box) {
            misses[k] = nil
            okCache[k] = now
            return true
        }
        missCache[k] = now
        let n = (misses[k] ?? 0) + 1
        misses[k] = n
        return n < 3
    }

    private func key(_ b: CGRect) -> String {
        "\(Int(b.midX * 20))-\(Int(b.midY * 20))"
    }

    private func hasText(_ pb: CVPixelBuffer, _ box: CGRect) -> Bool {
        var ok = false
        let r = VNRecognizeTextRequest { res, _ in
            let obs = (res as? VNRecognizeTextRequest)?.results ?? []
            ok = !obs.isEmpty
        }
        r.recognitionLevel = .fast
        r.regionOfInterest = box.insetBy(dx: -0.01, dy: -0.01)
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([r])
        return ok
    }
}
