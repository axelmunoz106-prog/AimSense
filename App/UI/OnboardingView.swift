import SwiftUI

/// Primer uso: lo mínimo para que la vibración del sistema esté encendida.
struct OnboardingView: View {
    @ObservedObject private var settings = Settings.shared
    @State private var tested = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Antes de jugar") {
                    Label("Ajustes › Sonidos y vibración › Vibración del sistema: activada",
                          systemImage: "gearshape")
                    Label("Configura AimSense con CODM cerrado", systemImage: "gamecontroller")
                }
                Section("Comprueba la vibración") {
                    Button("Probar ahora") {
                        Feedback.shared.triplePulse()
                        Seeker.shared.update(norm: 0.6, pan: 0, active: true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Seeker.shared.silence() }
                        tested = true
                    }
                    if tested {
                        Button("Se siente, entrar") { settings.onboarded = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Bienvenido")
        }
    }
}
