# Mover la mira: cómo funciona y cómo dejarlo andando

AimSense mueve la mira **de verdad** (no solo suena y vibra) por dos vías. La
primera que funcione es la que se usa; en la app se ve en *Mover la mira → Vía*.

| Vía | Cómo llega al juego | Cuándo sirve |
| --- | --- | --- |
| **AimTouch en CODM** | Un dylib dentro de CODM sintetiza toques con UIKit (como ZSFakeTouch/KIF). AimSense le manda las órdenes por `127.0.0.1:8765`. | Siempre: el toque nace dentro del juego. Requiere instalar CODM con el dylib inyectado. |
| **IOHID** | AimSense inyecta dedos en el sistema con las funciones privadas de IOHID (`IOHIDEventSystemClient`). | Sin tocar CODM. En iOS reciente suele hacer falta un entitlement privado; si no está, iOS descarta los eventos sin avisar. |

## 1. Instalar AimTouch dentro de CODM (la vía fiable)

1. En el repo, Actions → **AimTouch dylib** → descargar el artifact `AimTouch-dylib` (`AimTouch.dylib`).
2. Conseguir el IPA **descifrado** de CODM (el mismo que se usó para analizarlo en `docs/CODM_IPA.md`).
3. Firmarlo con ESign / Sideloadly / Feather **inyectando `AimTouch.dylib`** en el binario de CODM (en ESign: *Firma → Ajustes avanzados → Inyectar dylib*).
4. Instalarlo y abrir CODM. En el registro de AimSense aparece `· [toque] AimTouch conectado (127.0.0.1:8765)` en cuanto CODM abre con el dylib y AimSense está en partida.

Con esa vía, *Probar arrastre* en AimSense (con CODM al frente, en el campo de entrenamiento) mueve la cámara hacia abajo unos 60 pt: es la prueba de que el puente está vivo.

## 2. Ajustes que hay que tocar

En AimSense, *Mover la mira*:

- **Arrastre (pt por grado)**: sensibilidad real del juego. Si con un objetivo a 10° la mira se queda corta, súbelo; si se pasa de largo y oscila, bájalo.
- **Tope por toque**: cuántos puntos puede arrastrar en un solo fotograma.
- **Dedo en x / y**: dónde apoya el dedo. Con AimTouch son fracciones de la imagen del juego (x a la derecha, y hacia abajo); con IOHID van en los ejes del panel en vertical. Súbelo/bájalo si cae sobre un botón del HUD.
- **Invertir eje X / Y**: solo para IOHID (el dylib usa los ejes del juego).
- **Al disparar**: el solver empuja ×1,6 y no ensancha la zona muerta mientras `FireDetector` ve fuego, para pegar en el brinco del retroceso.

## 3. Cómo piensa el solver

`AimSolver` calcula el error angular al objetivo (con predicción y retroceso), lo pasa a puntos con *Arrastre* y lo manda a `TouchInjector`:

- Con dylib: `A <ancla>` al empezar, `M <dx> <dy>` en cada fotograma y `U` al perder el objetivo o 0,2 s sin mover (así el juego no se queda con un dedo pegado). El dylib re-ancla solo si el dedo se va del borde.
- Sin dylib: un gesto completo (apoyar, mover en tres pasos, levantar) por orden, con las coordenadas pasadas a la orientación física del panel.

## 4. Diagnóstico

- *Estado → Toques*: sube si el solver está mandando órdenes.
- *Mover la mira → Vía*: `AimTouch en CODM` / `IOHID` / `sin vía`.
- *Registros*: `IOHID listo`, `AimTouch conectado`, `AimTouch desconectado`.

Si *Toques* sube y la mira no se mueve: con IOHID significa que iOS descartó los eventos (falta el dylib o el entitlement); con AimTouch significa que la ventana del juego no recibió los toques (mira el registro, el dylib avisa de lo que falta).
