# Cómo funciona AimSense dentro de CODM

```mermaid
flowchart TB
    subgraph G["Proceso de CODM"]
        R["Render"]
    end

    subgraph SYS["Servicios del sistema (mediadores)"]
        CS["Compositor / CoreSurface"]
        LS["LaunchServices + SpringBoard"]
        AU["Servidor de audio y háptica"]
    end

    subgraph OURS["Nuestros procesos"]
        EXT["Extensión de difusión"]
        APP["App host"]
    end

    R -->|"el sistema ya compone cada frame"| CS
    CS -->|"copia del framebuffer (ReplayKit)"| EXT
    EXT -->|"bus mmap en App Group"| APP
    APP -->|"vibración y click"| AU
    AU -->|"se mezcla sobre el juego"| R
    APP -->|"pide abrir la app"| LS
    LS -->|"lanza"| R

    APP -.->|"SIN canal directo"| R
    G -.->|"no nos ve, no nos carga"| OURS
```

## No hay conexión. Ese es el punto

Con CODM no se conecta nada. No hay socket, no hay handshake, no hay hook, no hay
librería cargada. CODM no sabe que nuestra app existe: no la enumera, no la detecta,
no le habla. Y nuestra app tampoco habla con CODM.

Lo que hay son tres acoplamientos indirectos, cada uno mediado por un servicio del
sistema que ya existía antes de nosotros.

### 1. La pantalla: ReplayKit, no CODM

El sistema compone la pantalla en cada frame de todas formas. ReplayKit lo único que
hace es entregar una copia de ese framebuffer ya compuesto a nuestra extensión. CODM
no participa: no le pedimos nada, no interceptamos su render, no nos metemos en su
bucle de dibujado.

Es el equivalente a poner un espejo delante de la pantalla. Por eso el juego no puede
romperse por nuestra causa: si la extensión muere, CODM sigue exactamente igual.

El precio es que la copia viene por un camino lento y compartido (compositor → IPC →
escalado), y eso es lo que mete los ~25 ms de la captura.

### 2. La salida: servidor de audio y háptica, no CODM

Nuestros clicks y vibraciones van al servidor de audio del sistema, que los mezcla por
encima del audio del juego gracias a `T.mixWithOthers`. El juego no se entera: no le
bajamos el sonido, no lo sustituimos, no lo procesamos.

Igual con la vibración: `AudioServicesPlaySystemSound` habla con el motor háptico del
sistema. CODM también vibra por ahí, y por eso hay que distinguir la firma (pulsos
cortos nuestros, golpes largos los suyos).

### 3. El lanzamiento: LaunchServices

Lo único que toca a CODM de forma nominal es el momento de abrirlo. Pedimos a
LaunchServices que lance el bundle ID `com.activision.callofduty.shooter`, y SpringBoard
lo abre como si hubieras pulsado el icono. Un evento, una vez, al armar.

Después de eso, nada más. No hay sesión abierta entre las dos apps.

## Qué sabe la app, y por dónde

| Dato | Cómo lo obtiene |
| --- | --- |
| Si CODM está instalado | Consulta a LaunchServices |
| Si CODM está al frente | Monitor de estado de SpringBoard |
| Dónde están los enemigos | Solo píxeles del framebuffer |
| Dónde estás apuntando | Solo el centro de la pantalla |
| Si estás disparando | Solo píxeles (munición y flash) |
| Tu sensibilidad | Solo si la lees del contenedor de CODM |

Y lo que nunca sabe: ángulos de cámara reales, hitboxes exactos, posiciones en el
mundo, estado de la partida, munición real. Todo es inferencia desde la imagen. Por eso
el sistema sugiere y no controla: le falta el dato duro.

Ese dato duro solo lo tendrías por la vía VPN, y aun así sería a nivel de paquetes IP,
tampoco hablando con la app.

## Por qué esto importa para el ban

El anti-cheat ACE inspecciona el proceso de CODM: imágenes cargadas, memoria, integridad
del binario. Nosotros no estamos en ese proceso. No hay nada que enumerar.

Las únicas huellas visibles son dos, y las dos son legítimas:

- Un indicador de grabación de pantalla activo (lo mismo que OBS o una difusión de Twitch).
- Una sesión de audio en segundo plano (lo mismo que un reproductor de música).

Ninguna de las dos es motivo de sanción, y ninguna es interpretable como "cliente
modificado".

## La consecuencia práctica

Como no hay conexión, no hay sincronización. La app no sabe cuándo empieza la partida,
ni cuándo cambias de arma, ni cuándo entras en un vehículo. Se enterará de lo que pase
en pantalla, con 25 ms de retraso, y nada más.

Eso explica tres cosas del diseño y no son caprichos:

- El autodiagnóstico es de pipeline, no de juego: es lo único verificable desde fuera.
- El detector de fuego es por píxeles: no hay otro camino.
- El FOV es estrecho: sin saber la cámara, hay que limitar el área de la que te atreves
  a hablar.

Así que la respuesta corta es: se conecta por el sistema, no con el juego. Tres
servicios del sistema, ninguna línea directa, y el juego ni se entera.

## Cómo la app deduce que estás en partida

No puede saberlo: no hay canal. Así que lo infiere de la imagen, con cuatro señales
que solo existen dentro de una partida, y con histéresis para que un marcador o una
pantalla de muerte no la desarmen. Ninguna señal sola basta.

| Señal | Por qué funciona | Peso |
| --- | --- | --- |
| Dígitos en el recorte de munición | El contador solo está en partida | 0,45 |
| Varianza del minimapa (arriba izquierda) | Un minimapa real tiene detalle; un menú es plano | 0,25 |
| Energía de movimiento en la banda central | En partida hay movimiento constante; en menú, no | 0,20 |
| Orientación horizontal | CODM solo es horizontal en partida | 0,10 |

Entrada con umbral 0,55 sostenido 1,2 s. Salida con 0,35 durante 2,5 s. Esa asimetría
es lo que evita falsos desarmes al abrir el marcador.

### Cómo lo afinas

- Menú principal de CODM: el score debe quedarse por debajo de 0,35. Si marca 0,5 o
  más, la señal de movimiento está disparando con animaciones de fondo: sube el umbral
  de 2.2 a 4.0 en `motionEnergy`.
- Partida real: el score debe pasar de 0,9. Si el minimapa no detecta, el umbral de
  varianza 420 es alto para tu brillo: bájalo a 300.
- El estado debe tardar más de un segundo en pasar a EN PARTIDA. Si cambia al instante,
  la histéresis no está actuando y estás leyendo antes de tiempo.

### Límites honestos

La pantalla de muerte y el marcador bajan munición y minimapa, pero el movimiento sigue
y la histéresis de 2,5 s los absorbe. Si tu partida tiene mucho tiempo muerto, sube
`below` a 20. El menú de armas dentro de partida sí puede desarmar: es aceptable, al
cerrarlo se rearma. En Práctica vs. Bots funciona igual, y ahí es donde lo pruebas.

## Orden de prueba (canales de guiado)

1. Onboarding: debe vibrar y sonar un tono al pulsar "Probar vibración".
2. En partida, con objetivo: el tono sube de altura al acercarte y el zumbido aparece
   solo bajo 1,6°.
3. Dispara 30 tiros en Práctica y mira el contador: si baja del 50%, sube la zona muerta
   a 1,2.
4. Reinicia el modelo de retroceso y repite: el dy debería compensar solo tras 3 bursts.

| Fallo | Cobertura |
| --- | --- |
| CHHapticEngine muere en fondo | stoppedHandler desactiva y cae a vibración de sistema |
| Engine de audio interrumpido | Observador de interrupción + restart |
| Sin cruz detectable | Vuelve al centro geométrico |
| Sin acceso al contenedor | hFov se queda en 80° |
| Kalman divergente | reset al perder objetivo |

## En el código

| Acoplamiento | Dónde vive |
| --- | --- |
| Copia del framebuffer (ReplayKit) | `Broadcast/SampleHandler.swift` |
| Bus mmap en el App Group | `Shared/SharedBus.swift` |
| Sesión de audio con `T.mixWithOthers` | `App/Core/BackgroundKeeper.swift` |
| Vibración y click | `App/Core/Haptics.swift` |
| Abrir CODM con LaunchServices | `App/Core/CODM.swift` |
| App al frente (monitor de SpringBoard) | `App/Core/FrontmostApp.swift` |
| Detector de fuego por píxeles (flash y munición) | `Shared/FireDetector.swift` |
| Detección de partida (cuatro señales + histéresis) | `Shared/MatchDetector.swift` |
| Estados de armado (espera partida → asiste → suelta) | `App/Core/ArmController.swift` |
| Juego al frente con imagen viva | `App/Core/GameLink.swift` |
| Canal continuo de audio (zona muerta + paneo) | `App/Core/Seeker.swift` |
| Haptics con respaldo de sistema | `App/Core/Haptics.swift` |
| Filtro de posición | `App/Core/Kalman.swift` |
| Cruz real en pantalla | `App/Core/Crosshair.swift` |
| Elección de objetivo | `App/Core/Threat.swift` |
| Retroceso aprendido por ráfaga | `App/Core/RecoilModel.swift` |
| Sensibilidad leída del contenedor | `App/Core/ContainerSens.swift` |
| Contador de aciertos | `App/Core/Scoreboard.swift` |
| Error angular y salida a los canales | `App/Core/AimSolver.swift` |
