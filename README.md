# AimSense

Asistente de puntería por háptica y audio para CODM en iOS. Sin inyección, sin
jailbreak y sin tocar el proceso del juego: usa ReplayKit para ver la pantalla y
el servidor del sistema para vibrar y sonar encima del juego.

[![Build](https://github.com/axelmunoz106-prog/AimSense/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/axelmunoz106-prog/AimSense/actions/workflows/build.yml)

## Qué hace

- Copia la pantalla con la extensión de difusión, la encaja en 640×360 y la
  publica en una memoria compartida del App Group (seqlock, 3 ranuras).
- Detecta enemigos por color (tres bandas calibrables más un barrido general que
  cubre cualquier tamaño) o con un modelo CoreML si está `AimSenseHead.mlpackage`.
- Descarta falsos positivos con persistencia entre frames, OCR de la placa de
  nombre y un baseline adaptativo de rojez; elige objetivo con ThreatScorer
  (cercanía a la mira, acercamiento, tamaño y permanencia) y lo suaviza con
  Kalman. Si la detección falla un instante, mantiene al objetivo 1,5 s
  extrapolando su velocidad.
- Guía con un tono que sube al acercarte y se panea al lado del enemigo, más
  pulsos hápticos que se vuelven continuos sobre el objetivo; en ráfaga ensancha
  la zona muerta, compensa el retroceso aprendido y pide menos frames para
  enganchar antes al enemigo.
- Cuenta tiros y aciertos, y guarda presets de umbrales por mapa.

## Estado y verificación

Cada push a `main` compila la app para dispositivo (Release, sin firma) en
GitHub Actions y publica el IPA como artefacto:

1. Actions → run más reciente → Artifacts → `AimSense-ipa`.
2. Firmar con ESign: `Broadcast.appex` con su perfil y `AimSense.app` con el
   principal. Instalar.
3. En la app, al final de la pantalla principal, debe verse la versión
   (`AimSense 1.4`); el registro de arranque la escribe también.

## Requisitos

- Mac con Xcode 15+ y `brew install xcodegen` (o usa Actions, que ya lo hace).
- iPhone, certificado de desarrollador de pago, ESign.
- App Group `group.com.tudominio.aimsense` y dos App IDs con App Groups. En
  firmas de terceros (ESign) el grupo efectivo está en los entitlements y la app
  lo resuelve sola (por ejemplo `group.Candy2`).

## Compilar

```
./build.sh   ->   build/ipa/AimSense.ipa (sin firmar)
```

## Primer uso

1. Ajustes › Sonidos y vibración › Vibración del sistema: ON.
2. Onboarding: confirmar que se siente la vibración.
3. Pulsar la difusión, luego Activo (AIM ASSIST).
4. Práctica vs. bots: el tono sube al acercar la mira y los pulsos llegan
   encima del enemigo.

## Ajustes útiles

- **AIM ASSIST**: fuerza de los pulsos.
- **Zona muerta**: error mínimo para que el tono cambie y pulso continuo encima
  (subir a 1,0–1,2 si el aim assist del propio CODM te arrastra).
- **Campo de detección**: radio en puntos alrededor de la mira que se analiza
  (más grande = detecta más lejos de la cruz).
- **OCR de placa**: en Debug/Prueba, descarta candidatos sin texto en cajas
  grandes.

## Diagnóstico

- **Registros**: arranque con versión y App Group, frames, detección, objetivo
  fijado/perdido, error angular y pulsos.
- **Debug**: vista en vivo de lo que ve el detector, banda automática según el
  tamaño del enemigo, cajas con tamaño y posición, y señales de detección de
  partida.

## Cómo funciona por dentro

- `Broadcast/SampleHandler.swift`: recibe los frames de ReplayKit, los orienta,
  los encaja en 640×360 y los publica en el bus (`Shared/SharedBus.swift`).
- `App/Core/AssistEngine.swift`: lee el último frame íntegro y lo pasa por
  detección de partida, fuego, detector y apuntado.
- `Shared/Detector.swift` + `Shared/ColorDetector.swift` + `App/Core/PlateText.swift`:
  detección y filtrado de candidatos.
- `Shared/Tracker.swift` + `App/Core/Threat.swift` + `App/Core/Kalman.swift`:
  elección y seguimiento del objetivo.
- `App/Core/AimSolver.swift` + `App/Core/Seeker.swift` + `App/Core/Feedback.swift`:
  error angular → tono y pulsos.
- `App/Core/BackgroundKeeper.swift` e `App/Core/Haptics.swift`: audio y háptica
  en segundo plano (con respaldo de vibración del sistema).

## Dentro de CODM

No hay conexión con el juego: tres acoplamientos mediados por el sistema
(ReplayKit, servidor de audio y háptica, LaunchServices). Está explicado en
[docs/COMO_FUNCIONA.md](docs/COMO_FUNCIONA.md).

## Calibrar el modo color (por bandas)

El detector busca en tres bandas (cerca, media y lejos), cada una con su paso de
muestreo, su tamaño esperado y su exigencia de forma; después pasa un barrido
general por toda la zona para tamaños intermedios. Se calibra desde Debug:

- A 25 m, banda "media". Ajusta y guarda.
- A 60 m, apuntando al centro, banda "lejos": la placa es de 4 px y a mano no
  aciertas, pulsa "Auto ahora" y afina con Densidad.
- La banda automática sigue al enemigo más grande; desactívala si quieres fijar
  una banda a mano.
- Desactiva "Auto-ajuste al capturar" al terminar o recalibrará cada 0,3 s.

Límite honesto: el modo color pierde con enemigos a cubierto y con skins rojas a
media distancia. Es un respaldo usable; el salto es el modelo.

## Dataset

Los pasos están en [train/README.md](train/README.md).
