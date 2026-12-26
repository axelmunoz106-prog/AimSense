import SwiftUI
import UIKit
import CoreVideo

struct DebugPreview: View {
    @State private var img: UIImage?
    @State private var boxes: [(CGRect, String)] = []
    @State private var cfg = ColorConfig.load()
    @State private var band = 1          // 0 cerca · 1 media · 2 lejos
    @AppStorage("dbgAutoBand") private var autoBand = true
    @AppStorage("dbgAuto") private var auto = true
    @State private var autoText = ""
    @State private var boxInfo: [String] = []
    @State private var bandStreak = 0
    @State private var aimPoint: CGPoint?

    private var active: Binding<BandConfig> {
        switch band {
        case 0: return $cfg.near
        case 2: return $cfg.far
        default: return $cfg.mid
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ZStack {
                    if let img { Image(uiImage: img).resizable().scaledToFit() } else { Color.black }
                    GeometryReader { g in
                        ForEach(Array(boxes.enumerated()), id: \.offset) { _, b in
                            Rectangle()
                                .stroke(color(b.1), lineWidth: 2)
                                .frame(width: b.0.width * g.size.width,
                                       height: b.0.height * g.size.height)
                                .offset(x: b.0.minX * g.size.width,
                                        y: (1 - b.0.maxY) * g.size.height)
                        }
                    }
                    GeometryReader { g in
                        if let p = aimPoint {
                            Circle()
                                .stroke(Color.purple, lineWidth: 2)
                                .frame(width: 12, height: 12)
                                .position(x: p.x * g.size.width, y: (1 - p.y) * g.size.height)
                        }
                    }
                }
                .frame(height: 190)

                Text("\(boxes.count) cajas · \(boxes.filter { $0.1 == "lejos" }.count) lejos")
                    .font(.caption)
                if !autoText.isEmpty {
                    Text(autoText).font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(boxInfo, id: \.self) { line in
                    Text(line).font(.caption2).foregroundStyle(.secondary)
                }

                Picker("Banda", selection: $band) {
                    Text("cerca").tag(0); Text("media").tag(1); Text("lejos").tag(2)
                }.pickerStyle(.segmented)
                .disabled(autoBand)
                Toggle("Banda automática (según el enemigo)", isOn: $autoBand)

                Group {
                    slider("R mínimo", active.rMin, 80...180)
                    slider("Delta", active.delta, 20...95)
                    slider("Paso", active.step, 2...10)
                    slider("Ancho mín.", active.wMin, 2...40)
                    slider("Alto mín.", active.hMin, 1...20)
                    slider("Densidad", Binding(get: { Int(Double(active.wrappedValue.minDensity) * 100) },
                        set: { active.wrappedValue.minDensity = Float($0) / 100 }), 5...40)
                }

                Toggle("Banda activa", isOn: active.enabled)
                Toggle("Auto-ajuste al capturar", isOn: $auto)

                HStack {
                    Button("Auto ahora") {
                        if let pb = lastBuffer() {
                            var b = active.wrappedValue
                            ColorTuner.propose(pb, roi: Detector.shared.roi(CGFloat(K.fw), CGFloat(K.fh)),
                                               band: &b)
                            active.wrappedValue = b
                        }
                    }
                    Button("Guardar") { Settings.shared.colorConfig = cfg }
                    Button("Reiniciar") { cfg.reset() }
                }
                .buttonStyle(.bordered)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Detección de partida").font(.headline)
                    signal("munición", MatchDetector.shared.ammo, 0.45)
                    signal("minimapa", MatchDetector.shared.hud, 0.25)
                    signal("movimiento", MatchDetector.shared.motion, 0.20)
                    signal("horizontal", MatchDetector.shared.landscape, 0.10)
                    Text(String(format: "score %.2f · estado %@",
                                MatchDetector.shared.score,
                                MatchDetector.shared.state == .inMatch ? "EN PARTIDA" : "fuera"))
                        .font(.caption.bold())
                }
            }
            .padding()
        }
        .onAppear {
            Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in grab() }
        }
    }

    private func slider(_ t: String, _ v: Binding<Int>, _ r: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(t): \(v.wrappedValue)").font(.caption)
            Slider(value: Binding(get: { Double(v.wrappedValue) },
                                  set: { v.wrappedValue = Int($0) }),
                   in: Double(r.lowerBound)...Double(r.upperBound))
        }
    }

    private func signal(_ t: String, _ on: Bool, _ w: Double) -> some View {
        HStack {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(on ? Color.green : Color.gray)
            Text(t); Spacer(); Text(String(format: "%.2f", w)).foregroundStyle(.secondary)
        }
    }

    private func color(_ tag: String) -> Color {
        tag == "lejos" ? .yellow : tag == "media" ? .green : .cyan
    }

    private func lastBuffer() -> CVPixelBuffer? {
        guard let h = SharedBus.shared.header,
              let src = SharedBus.shared.slot(Int(h.pointee.slot)) else { return nil }
        var raw = [UInt8](repeating: 0, count: K.fbytes)
        memcpy(&raw, src, K.fbytes)
        return SharedBus.shared.buffer(raw)
    }

    private func grab() {
        guard let pb = lastBuffer() else { return }
        let roi = Detector.shared.roi(CGFloat(K.fw), CGFloat(K.fh))

        if auto {
            var b = active.wrappedValue
            ColorTuner.propose(pb, roi: roi, band: &b)
            active.wrappedValue = b
        }

        let found = ColorDetector.find(pb, roi: roi, config: cfg,
                                       minDelta: Int(RedBaseline.shared.threshold()))
        boxes = found.map {
            ($0.box, ColorTuner.inferBand(boxHeightPx: Int($0.box.height * CGFloat(K.fh))))
        }
        // Cada caja con su tamaño, banda y posición en pantalla.
        boxInfo = found.sorted { $0.box.height > $1.box.height }.prefix(3).enumerated().map { i, t in
            let hp = Int(t.box.height * CGFloat(K.fh)), wp = Int(t.box.width * CGFloat(K.fw))
            let b = ColorTuner.inferBand(boxHeightPx: hp)
            let px = Int(t.box.midX * 100), py = Int((1 - t.box.midY) * 100)
            return "caja \(i + 1): \(wp)×\(hp) px → \(b) · x \(px)% y \(py)%"
        }
        // Banda automática: por el tamaño del enemigo más grande y su altura en
        // pantalla (arriba suele estar más lejos), con histéresis de 2 capturas
        // para que no salte entre bandas.
        if autoBand, let best = found.max(by: { $0.score < $1.score }) {
            let hpx = Int(best.box.height * CGFloat(K.fh))
            let ypct = Int((1 - best.box.midY) * 100)
            var b = hpx <= 6 ? 2 : (hpx <= 12 ? 1 : 0)
            if ypct < 35 && b == 0 && hpx < 16 { b = 1 }
            if b == band {
                bandStreak = 0
            } else {
                bandStreak += 1
                if bandStreak >= 2 {
                    band = b
                    bandStreak = 0
                }
            }
            let names = ["cerca", "media", "lejos"]
            autoText = "Auto: \(names[band]) · caja \(hpx) px · y \(ypct)%"
        } else if found.isEmpty {
            autoText = autoBand ? "Auto: esperando enemigo…" : ""
            bandStreak = 0
        }

        // Punto de apuntado con predicción (mismo cálculo que AimSolver).
        if Settings.shared.predictAim, let t = Tracker.shared.current.target {
            let horizon = Latency.median + 0.02 + Settings.shared.predictMs / 1000.0
            let x = min(1, max(0, t.box.midX + t.vx * CGFloat(horizon)))
            let y = min(1, max(0, t.box.midY + t.vy * CGFloat(horizon)))
            aimPoint = CGPoint(x: x, y: y)
        } else {
            aimPoint = nil
        }

        if let ctx = CGContext(data: nil, width: K.fw, height: K.fh, bitsPerComponent: 8,
                               bytesPerRow: K.fw * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                   | CGBitmapInfo.byteOrder32Little.rawValue) {
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            memcpy(ctx.data, CVPixelBufferGetBaseAddress(pb), K.fbytes)
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            if let cg = ctx.makeImage() { img = UIImage(cgImage: cg) }
        }
    }
}
