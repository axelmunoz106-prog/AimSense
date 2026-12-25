import SwiftUI

@main
struct AimSenseApp: App {
    init() {
        _ = Detector.shared.load()
        Haptics.shared.prepare()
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
