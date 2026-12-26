import SwiftUI

@main
struct AimSenseApp: App {
    init() {
        Log.load()
        _ = Detector.shared.load()
        Haptics.shared.start()
        Seeker.shared.start()
        Detector.shared.refreshFov()
        Log.i("app", "AimSense \(K.version) · arranque · entitlements \(K.entitledGroups()) · grupo \(K.group) · bus \(SharedBus.shared.header != nil ? "ok" : "sin App Group") · CODM \(CODM.bundleID ?? "pendiente") · modelo \(Detector.shared.modelReady ? "sí" : "no")")
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        if settings.onboarded {
            ArmView()
        } else {
            OnboardingView()
        }
    }
}
