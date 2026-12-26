import Foundation
import Combine

/// Ajustes que comparten la interfaz y el detector. Se guardan en el App Group
/// para que sobrevivan a los reinicios.
final class Settings: ObservableObject {
    static let shared = Settings()

    /// Radio del campo de visión en puntos (la ROI se centra en la mira).
    @Published var fovDp: Double
    /// Confianza mínima del modelo para aceptar una detección.
    @Published var minScore: Float
    /// Fuerza del Aim Assist, 0.1 a 1.0.
    @Published var strength: Double
    /// El asistente está armado (vibra cuando hay objetivo).
    @Published var armed: Bool
    /// Ya pasó por el onboarding.
    @Published var onboarded: Bool

    private let defaults: UserDefaults
    private var bag = Set<AnyCancellable>()

    /// Configuración de las tres bandas del detector por color.
    var colorConfig: ColorConfig {
        get { ColorConfig.load() }
        set { newValue.save() }
    }

    private init() {
        let d = UserDefaults(suiteName: K.group) ?? .standard
        defaults = d
        fovDp = d.object(forKey: "fovDp") as? Double ?? 40
        minScore = Float(d.object(forKey: "minScore") as? Double ?? 0.35)
        strength = d.object(forKey: "strength") as? Double ?? 0.8
        armed = false
        onboarded = d.bool(forKey: "onboarded")

        // Guarda un poco después de cada cambio (objectWillChange avisa antes).
        objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.save() }
            }
            .store(in: &bag)
    }

    private func save() {
        defaults.set(fovDp, forKey: "fovDp")
        defaults.set(Double(minScore), forKey: "minScore")
        defaults.set(strength, forKey: "strength")
        defaults.set(onboarded, forKey: "onboarded")
    }
}
