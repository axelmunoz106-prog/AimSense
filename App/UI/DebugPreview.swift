import SwiftUI
import UIKit
import CoreVideo

/// Muestra el último frame del bus con las cajas detectadas, para afinar sin entrar al juego.
struct DebugPreview: View {
    @State private var img: UIImage?
    @State private var boxes: [CGRect] = []
    @State private var hits = 0
    @State private var t = ColorThresholds()

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                if let img { Image(uiImage: img).resizable().scaledToFit() } else { Color.black }
                GeometryReader { g in
                    ForEach(Array(boxes.enumerated()), id: \.offset) { _, b in
                        Rectangle().stroke(.green, lineWidth: 2)
                            .frame(width: b.width * g.size.width, height: b.height * g.size.height)
                            .offset(x: b.minX * g.size.width,
                                    y: (1 - b.maxY) * g.size.height)
                    }
                }
            }
            .frame(height: 200)

            Text("\(hits) aciertos").font(.caption)
            Slider(value: Binding(get: { Double(t.rMin) },
                                  set: { t.rMin = Int($0) }), in: 80...180) { Text("R mínimo") }
            Slider(value: Binding(get: { Double(t.delta) },
                                  set: { t.delta = Int($0) }), in: 20...90) { Text("Delta") }
        }
        .padding()
        .onAppear { Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in grab() } }
    }

    private func grab() {
        guard let h = SharedBus.shared.header,
              let src = SharedBus.shared.slot(Int(h.pointee.slot)) else { return }
        let w = K.fw, ht = K.fh
        var raw = [UInt8](repeating: 0, count: K.fbytes)
        memcpy(&raw, src, K.fbytes)

        let roi = Detector.shared.roi(CGFloat(w), CGFloat(ht))
        let found = ColorDetector.find(SharedBus.shared.buffer(raw), roi: roi, t: t)
        boxes = found.map(\.box)
        hits = found.count

        let cs = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(data: &raw, width: w, height: ht, bitsPerComponent: 8,
                               bytesPerRow: w * 4, space: cs,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                   | CGBitmapInfo.byteOrder32Little.rawValue),
           let cg = ctx.makeImage() {
            img = UIImage(cgImage: cg)
        }
    }
}
