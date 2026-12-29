import SwiftUI

@main
struct AimSenseApp: App {
    init() {
        Log.load()
        AimSenseApp.copiaOffsets()
        _ = Detector.shared.load()
        Haptics.shared.start()
        Seeker.shared.start()
        Detector.shared.refreshFov()
        Log.i("app", "AimSense \(K.version) · arranque · entitlements \(K.entitledGroups()) · grupo \(K.group) · bus \(SharedBus.shared.header != nil ? "ok" : "sin App Group") · CODM \(CODM.bundleID ?? "pendiente") · modelo \(Detector.shared.modelReady ? "sí" : "no")")
    }

    /// Si el dylib de CODM dejó su volcado de clases IL2CPP en el contenedor del
    /// juego (Documents/aimtouch_offsets.txt), se copia al registro de AimSense
    /// (la app tiene permiso de lectura de los contenedores de otras apps).
    private static func copiaOffsets() {
        let base = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: base,
                includingPropertiesForKeys: nil) else { return }
        for d in dirs {
            let f = d.appendingPathComponent("Documents/aimtouch_offsets.txt")
            guard let txt = try? String(contentsOf: f, encoding: .utf8) else { continue }
            let lines = txt.split(separator: "\n").prefix(400)
            Log.i("offsets", "volcado de CODM: \(lines.count) líneas")
            for l in lines { Log.i("offsets", String(l)) }
            return
        }
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    @ObservedObject private var settings = Settings.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if settings.onboarded {
                ArmView()
            } else {
                OnboardingView()
            }
        }
        .onChange(of: phase) { _, p in
            Haptics.shared.setForeground(p == .active)
        }
    }
}
