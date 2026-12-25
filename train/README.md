# Dataset y modelo

1. Graba con la difusión activa, 10 min de Práctica vs. Bots.
2. Extrae frames a 3 fps: `ffmpeg -i in.mp4 -vf fps=3 f/%04d.png`
3. Etiqueta con labelImg, clase única "head", formato YOLO.
4. 1500-2000 frames. 80/20 train/val.
5. `python export.py` -> `AimSenseHead.mlpackage`
6. Arrastra el `.mlpackage` a `App/` y ejecuta `./build.sh`

Antes del paso 5 hace falta entrenar:

```bash
pip install ultralytics
python train.py
```

`train.py` deja los pesos en `runs/detect/train/weights/best.pt`, que es lo que
lee `export.py`.

Estructura que espera `data.yaml`:

```
dataset/AimSense/
  images/train  images/val
  labels/train  labels/val
```

Si no hay modelo en `App/`, la app usa el detector por color (modo por defecto).
