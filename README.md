# AimSense

Asistente de puntería por háptica para CODM. Sin inyección, sin jailbreak.

## Requisitos
- Mac con Xcode 15+, brew install xcodegen
- iPhone, certificado de desarrollador de pago, ESign
- App Group group.com.tudominio.aimsense y DOS App IDs con App Groups

## Compilar
./build.sh  ->  build/ipa/AimSense.ipa (sin firmar)

## Firmar con ESign
1. Firmar Broadcast.appex con el perfil .Broadcast
2. Firmar AimSense.app con el perfil principal
3. Instalar

## Primer uso
1. Ajustes › Sonidos y vibración › Vibración del sistema: ON
2. Onboarding: confirmar que se siente la vibración
3. Pulsar la difusión, luego AIM ASSIST 80%
4. Práctica vs. Bots

## Notas
- Modo color por defecto. Con AimSenseHead.mlpackage pasa a modelo.
- El botón Debug muestra lo que ve el detector.

## Cómo funciona
- `Broadcast/SampleHandler.swift` recibe los frames de la difusión, los encaja en
  960×540 y los publica en una memoria compartida del App Group (`Shared/SharedBus.swift`).
- `App/Core/AssistEngine.swift` lee el último frame, se lo pasa a `Tracker`
  (modelo CoreML o `ColorDetector`) y elige el objetivo más centrado.
- `App/Core/Haptics.swift` convierte la distancia entre la mira y ese objetivo en
  vibración: más fuerte y más seguida cuanto más cerca; el golpe seco es "a la
  derecha" y el suave "a la izquierda".
- `App/Core/BackgroundKeeper.swift` mantiene la app viva en segundo plano mientras
  se juega (por eso `UIBackgroundModes: audio`).

## Dataset
Los pasos están en [train/README.md](train/README.md).
