import Vision
import CoreVideo
import CoreGraphics

/// Confirmación por texto: una placa real tiene nombre; un skin rojo, no.
/// Pasa OCR solo a los candidatos y descarta los que no den texto en 2 intentos.
final class PlateText {
    static let shared = PlateText()

    private var misses: [String: Int] = [:]

    private init() {}

    func reset() { misses = [:] }

    func confirm(_ pb: CVPixelBuffer, _ box: CGRect) -> Bool {
        if hasText(pb, box) {
            misses[key(box)] = nil
            return true
        }
        let k = key(box)
        let n = (misses[k] ?? 0) + 1
        misses[k] = n
        return n < 2
    }

    private func key(_ b: CGRect) -> String {
        "\(Int(b.midX * 20))-\(Int(b.midY * 20))"
    }

    private func hasText(_ pb: CVPixelBuffer, _ box: CGRect) -> Bool {
        var ok = false
        let r = VNRecognizeTextRequest { res, _ in
            ok = !((res as? [VNRecognizedTextObservation]) ?? []).isEmpty
        }
        r.recognitionLevel = .fast
        r.regionOfInterest = box.insetBy(dx: -0.01, dy: -0.01)
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([r])
        return ok
    }
}
