import SwiftUI
import ReplayKit

/// Pantalla principal: armar el asistente, lanzar la difusión y ver el estado.
struct ArmView: View {
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var diag = Diag.shared
    @ObservedObject private var arm = ArmController.shared
    @State private var showDebug = false
    @State private var showCalibrar = false
    @State private var showLog = false
    @State private var broadcasting = false
    @State private var codmFront = false
    @State private var codmFrontKnown = false

    private var armStateText: String {
        switch arm.state {
        case .idle: return "en espera"
        case .preflight: return "comprobando"
        case .needBroadcast: return "falta difusión"
        case .launching: return "abriendo CODM"
        case .waitingGame: return "esperando partida"
        case .testing: return "autodiagnóstico"
        case .armed: return "EN PARTIDA"
        case .failed: return "error"
        }
    }

    var body: some View {
        let _ = diag.revision
        NavigationStack {
            Form {
                Section("Aim Assist") {
                    Toggle("Activo", isOn: $settings.armed)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(format: "AIM ASSIST %d%%", Int(settings.strength * 100)))
                            .font(.headline)
                        Slider(value: $settings.strength, in: 0.1...1.0, step: 0.05)
                        Text(String(format: "Zona muerta %.1f°", settings.deadZoneDeg))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $settings.deadZoneDeg, in: 0.4...2.0, step: 0.1)
                        Text(String(format: "Campo de detección %d pt (radio desde la mira)", Int(settings.fovDp)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $settings.fovDp, in: 25...80, step: 5)
                        Toggle("Auto apuntado con predicción", isOn: $settings.predictAim)
                        if settings.predictAim {
                            Text(String(format: "Predicción %.0f ms", settings.predictMs))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Slider(value: $settings.predictMs, in: 0...250, step: 10)
                        }
                    }
                }

                Section("Mover la mira") {
                    Toggle("Mover la mira con toques", isOn: $settings.moveAim)
                    if settings.moveAim {
                        Text(String(format: "Arrastre %.1f pt por grado · tope %.0f pt por toque",
                                    settings.aimGain, settings.aimMaxPt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $settings.aimGain, in: 0.5...12, step: 0.5)
                        Slider(value: $settings.aimMaxPt, in: 5...80, step: 5)
                        Text(String(format: "Dedo en x %.0f%% · y %.0f%% de la pantalla",
                                    settings.anchorX * 100, settings.anchorY * 100))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $settings.anchorX, in: 0.1...0.9, step: 0.02)
                        Slider(value: $settings.anchorY, in: 0.1...0.9, step: 0.02)
                        Toggle("Invertir eje X", isOn: $settings.invertAimX)
                        Toggle("Invertir eje Y", isOn: $settings.invertAimY)
                        LabeledContent("Vía", value: TouchInjector.shared.backend.rawValue)
                        Button("Probar arrastre") { TouchInjector.shared.probe() }
                        Text(TouchInjector.shared.backend == .dylib
                             ? "Los toques los mete AimTouch dentro de CODM: llegan al juego aunque iOS no deje inyectar desde fuera."
                             : "Con AimTouch inyectado en CODM los toques siempre llegan; sin él se usan los de IOHID (API privada, a veces iOS los descarta).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Partida") {
                    LabeledContent("Estado", value: armStateText)
                    if !arm.note.isEmpty {
                        Text(arm.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if arm.state == .waitingGame {
                        Button("Forzar ahora") { ArmController.shared.startTest() }
                            .buttonStyle(.bordered)
                    }
                    if arm.state != .idle {
                        Button("Detener") { ArmController.shared.disarm("desarmado a mano") }
                    }
                }

                Section("Difusión") {
                    HStack(spacing: 12) {
                        BroadcastPicker()
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(broadcasting ? "Difusión activa" : "Difusión detenida")
                                .font(.headline)
                            Text("1. Toca el botón y elige AimSense.\n2. En iOS, toca “Iniciar transmisión”.\n3. Activa “Activo” aquí; AimSense abrirá CODM.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("La difusión conecta la imagen del juego; AimSense mueve la mira inyectando toques.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Estado") {
                    LabeledContent("Bus", value: SharedBus.shared.header != nil ? "ok" : "tcp (sin App Group)")
                    LabeledContent("CODM", value: CODM.isInstalled ? "instalado" : "se detecta al abrir")
                    LabeledContent("CODM al frente", value: codmFrontKnown ? (codmFront ? "sí" : "no")
                        : (arm.state == .armed ? "sí (en partida)" : "—"))
                    LabeledContent("Fuego", value: diag.firing ? "sí" : "no")
                    LabeledContent("Modo", value: (Detector.shared.modelReady ? "modelo" : "color") + " + personas")
                    LabeledContent("Detector", value: String(format: "%.1f ms", diag.ms))
                    LabeledContent("Latencia", value: String(format: "%.0f ms", diag.latency))
                    LabeledContent("Error medio", value: String(format: "%.1f°", diag.avgErr))
                    LabeledContent("Detecciones", value: "\(diag.hits)")
                    LabeledContent("Pulsos", value: "\(diag.pulses)")
                    LabeledContent("Toques", value: "\(TouchInjector.shared.count)")
                    LabeledContent("FPS", value: String(format: "%.0f", diag.fps))
                    LabeledContent("Frames", value: "\(diag.frames)")
                    let c = diag.stage
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "coste/frame %.1f ms de 33 (%.0f%%)",
                                    c.reduce(0, +), c.reduce(0, +) / 33.3 * 100))
                            .font(.caption)
                        Text(String(format: "copia %.1f · partida %.1f · fuego %.1f · detect %.1f · solver %.1f",
                                    c[0], c[1], c[2], c[3], c[4]))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Prueba") {
                    Text("aciertos " + Scoreboard.shared.text).font(.caption)
                    LabeledContent("Con objetivo", value: String(format: "%.0f%% del tiempo", diag.targetRatio * 100))
                    Toggle("OCR de placa", isOn: $settings.plateOCR)
                    Button("Reiniciar contador") { Scoreboard.shared.reset() }
                    Button("Reiniciar retroceso") { RecoilModel.shared.reset() }
                }

                Section {
                    Button("Calibrar") { showCalibrar = true }
                    Button("Debug") { showDebug = true }
                    Button("Registros") { showLog = true }
                    Text("AimSense \(K.version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("AimSense")
            .sheet(isPresented: $showDebug) { DebugPreview() }
            .sheet(isPresented: $showCalibrar) { CalibrarView() }
            .sheet(isPresented: $showLog) { LogView() }
            .onChange(of: settings.armed) { _, on in
                if on {
                    ArmController.shared.arm()
                } else {
                    ArmController.shared.disarm("desarmado a mano")
                }
            }
            .task {
                CODM.refresh()
                _ = CODM.bundleID
                while !Task.isCancelled {
                    broadcasting = SharedBus.shared.writerActive
                    codmFrontKnown = FrontmostApp.bundleID != nil
                    codmFront = FrontmostApp.isCODM
                    _ = CODM.bundleID
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
    }
}

/// Prueba rápida para confirmar que la vibración se siente con el móvil en la mano.
struct CalibrarView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var diag = Diag.shared
    @State private var sent = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text("Con el móvil en la mano, pulsa el botón: deben llegar tres golpes secos.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button("Probar vibración") {
                    Feedback.shared.triplePulse()
                    Seeker.shared.update(norm: 0.6, pan: 0, active: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Seeker.shared.silence() }
                    sent = true
                }
                .buttonStyle(.borderedProminent)
                Button("Probar canal (tono + vibración)") {
                    AimSolver.shared.probe()
                }
                .buttonStyle(.bordered)
                if sent {
                    Text("¿No los has notado? Revisa Ajustes › Sonidos y vibración › Vibración del sistema.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(settings.fovDeg > 0
                         ? String(format: "FOV horizontal %.0f° (manual)", settings.fovDeg)
                         : "FOV horizontal automático")
                        .font(.caption)
                    Slider(value: Binding(get: { settings.fovDeg > 0 ? settings.fovDeg : 80 },
                                          set: { settings.fovDeg = $0; Detector.shared.refreshFov() }),
                           in: 40...120, step: 5)
                    HStack {
                        Text(String(format: "error actual %.1f°", AimSolver.shared.lastErrDeg))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Automático") {
                            settings.fovDeg = 0
                            Detector.shared.refreshFov()
                        }
                        .font(.caption)
                    }
                }
                .padding(.horizontal)
                Spacer()
            }
            .padding()
            .navigationTitle("Calibrar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }
}
