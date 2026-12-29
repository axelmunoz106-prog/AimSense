import Foundation
import Combine

/// Ajustes que comparten la interfaz y el detector. Se guardan en el App Group
/// para que sobrevivan a los reinicios.
final class Settings: ObservableObject {
    static let shared = Settings()

    /// Radio del campo de visión en puntos (la ROI se centra en la mira).
    @Published var fovDp: Double
    /// FOV horizontal en grados (0 = automático: contenedor de CODM o 80°).
    @Published var fovDeg: Double
    /// Confianza mínima del modelo para aceptar una detección.
    @Published var minScore: Float
    /// Fuerza del Aim Assist, 0.1 a 1.0.
    @Published var strength: Double
    /// Zona muerta del tono en grados (0,6 por defecto; 1,0 si el aim assist del
    /// propio CODM te arrastra).
    @Published var deadZoneDeg: Double
    /// Auto apuntado con predicción: guía al punto donde va a estar el enemigo
    /// (caja + velocidad × tiempo de vuelo) en vez de a la caja actual.
    @Published var predictAim: Bool
    /// Adelanto extra de la predicción en milisegundos (además de la latencia).
    @Published var predictMs: Double
    /// Confirmar candidatos con OCR de la placa (se apaga para medir su coste).
    @Published var plateOCR: Bool
    /// Mover la mira de verdad: inyecta arrastres táctiles (API privada de iOS).
    @Published var moveAim: Bool
    /// Puntos de arrastre por grado de error: la sensibilidad del juego.
    @Published var aimGain: Double
    /// Tope de puntos por cada arrastre inyectado (evita saltos bruscos).
    @Published var aimMaxPt: Double
    /// Punto de la pantalla (0...1, en retrato) donde se apoya el dedo inyectado.
    @Published var anchorX: Double
    @Published var anchorY: Double
    /// Invertir el sentido de cada eje si el juego gira al contrario.
    @Published var invertAimX: Bool
    @Published var invertAimY: Bool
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

    /// Recorte del contador de munición (normalizado, origen abajo-izquierda como
    /// Vision) donde la detección de partida busca dígitos. Por defecto, la
    /// esquina inferior izquierda del panel de arma de CODM (medido en capturas
    /// reales: "40 /∞" queda ahí), con ancho de sobra para cargadores de 3
    /// cifras tipo "120/300" de ametralladoras y rifles.
    var ammoCrop: CGRect {
        get {
            let x = defaults.object(forKey: "ammoX") as? Double ?? 0.385
            let y = defaults.object(forKey: "ammoY") as? Double ?? 0.095
            let w = defaults.object(forKey: "ammoW") as? Double ?? 0.13
            let h = defaults.object(forKey: "ammoH") as? Double ?? 0.09
            return CGRect(x: x, y: y, width: w, height: h)
        }
        set {
            defaults.set(Double(newValue.minX), forKey: "ammoX")
            defaults.set(Double(newValue.minY), forKey: "ammoY")
            defaults.set(Double(newValue.width), forKey: "ammoW")
            defaults.set(Double(newValue.height), forKey: "ammoH")
        }
    }

    private init() {
        let d = UserDefaults(suiteName: K.group) ?? .standard
        defaults = d
        fovDp = d.object(forKey: "fovDp") as? Double ?? 55
        fovDeg = d.object(forKey: "fovDeg") as? Double ?? 0
        minScore = Float(d.object(forKey: "minScore") as? Double ?? 0.35)
        strength = d.object(forKey: "strength") as? Double ?? 0.8
        deadZoneDeg = d.object(forKey: "deadZone") as? Double ?? 0.6
        predictAim = d.object(forKey: "predictAim") as? Bool ?? true
        predictMs = d.object(forKey: "predictMs") as? Double ?? 120
        plateOCR = d.object(forKey: "plateOCR") as? Bool ?? true
        moveAim = d.object(forKey: "moveAim") as? Bool ?? true
        aimGain = d.object(forKey: "aimGain") as? Double ?? 3.0
        aimMaxPt = d.object(forKey: "aimMaxPt") as? Double ?? 25
        anchorX = d.object(forKey: "anchorX") as? Double ?? 0.5
        anchorY = d.object(forKey: "anchorY") as? Double ?? 0.5
        invertAimX = d.object(forKey: "invertAimX") as? Bool ?? false
        invertAimY = d.object(forKey: "invertAimY") as? Bool ?? false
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
        defaults.set(fovDeg, forKey: "fovDeg")
        defaults.set(Double(minScore), forKey: "minScore")
        defaults.set(strength, forKey: "strength")
        defaults.set(deadZoneDeg, forKey: "deadZone")
        defaults.set(predictAim, forKey: "predictAim")
        defaults.set(predictMs, forKey: "predictMs")
        defaults.set(plateOCR, forKey: "plateOCR")
        defaults.set(moveAim, forKey: "moveAim")
        defaults.set(aimGain, forKey: "aimGain")
        defaults.set(aimMaxPt, forKey: "aimMaxPt")
        defaults.set(anchorX, forKey: "anchorX")
        defaults.set(anchorY, forKey: "anchorY")
        defaults.set(invertAimX, forKey: "invertAimX")
        defaults.set(invertAimY, forKey: "invertAimY")
        defaults.set(onboarded, forKey: "onboarded")
    }
}
