# Models

## AimSenseHead.mlmodelc (generado en cada build)
`tools/make_head.py` genera `App/AimSenseHead.mlmodel`: una imagen RGB 640×360 de
entrada y un mapa de rojez `redness` (360×640, 0..1) de salida, calculado con
una convolución 1×1 fija (2R − G − B). Xcode lo compila a `AimSenseHead.mlmodelc`
dentro del bundle y `Detector` lo usa:

- salida `redness` → cajas por umbral y agrupación (mismo criterio que el color);
- salidas `confidence` y `coordinates` (YOLO de ultralytics) → decodificador propio;
- observaciones de objetos de Vision → se usan tal cual.

En GitHub Actions se genera solo antes de `xcodegen`. En local hace falta
`python3 -m pip install coremltools numpy` antes de `./build.sh`.

## Modelo entrenado
Se puede sustituir por un `AimSenseHead.mlmodel` entrenado con
`train/train.py` y `train/export.py`: se copia a `App/AimSenseHead.mlmodel`
pisando el generado y el detector usará sus salidas (YOLO u objetos).
