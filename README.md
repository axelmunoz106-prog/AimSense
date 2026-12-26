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
- `App/Core/AssistEngine.swift` lee el último frame, se lo pasa a `Detector`
  (modelo CoreML o `ColorDetector`), y `Tracker` elige el objetivo más centrado.
- `App/Core/Haptics.swift` convierte la distancia entre la mira y ese objetivo en
  vibración: más fuerte y más seguida cuanto más cerca; el golpe seco es "a la
  derecha" y el suave "a la izquierda".
- `App/Core/BackgroundKeeper.swift` mantiene la app viva en segundo plano mientras
  se juega (por eso `UIBackgroundModes: audio`).

## Dentro de CODM
No hay conexión con el juego: tres acoplamientos mediados por el sistema
(ReplayKit, servidor de audio y háptica, LaunchServices). Está explicado en
[docs/COMO_FUNCIONA.md](docs/COMO_FUNCIONA.md).

## Dataset
Los pasos están en [train/README.md](train/README.md).

## Calibrar el modo color (por bandas)
El detector busca en tres bandas (cerca, media y lejos), cada una con su paso de
muestreo, su tamaño esperado y su exigencia de forma. Las largas se buscan solo en
el centro del FOV (es donde apuntas) y las cortas en todo el campo; al final se
fusionan con supresión de solapamiento. Se calibra desde el botón Debug:

- A 25 m, banda "media". Igual. Guarda.
- A 60 m, apuntando al centro, banda "lejos". Aquí el auto-ajuste es obligatorio:
  la placa es de 4 px y a mano no aciertas. Pulsa "Auto ahora" y afina con Densidad
  hasta que no marque el fuego del fondo.
- Desactiva "Auto-ajuste" al terminar o recalibrará sola cada 0,3 s y no podrás
  fijar nada.

Límite honesto: el modo color por bandas sigue perdiendo con enemigos a cubierto y
con skins rojas a media distancia. Es un respaldo usable, no el modelo.
