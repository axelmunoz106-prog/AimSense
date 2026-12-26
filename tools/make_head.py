#!/usr/bin/env python3
"""Genera App/AimSenseHead.mlmodel (cabezal de rojez para AimSense).

Entrada: imagen RGB 640x360 (0..255).
Salida:  redness [1, 360, 640] = clamp((2R - G - B) * 0.004 - 0.6, 0, 1)

Con redness > 0.25 el pixel cuenta como rojo (equivale a 2R-G-B > ~212).
Xcode compila este .mlmodel a .mlmodelc al construir la app.
"""
import os
import numpy as np
import coremltools as ct
from coremltools.models import datatypes, MLModel
from coremltools.models.neural_network import NeuralNetworkBuilder
from coremltools.proto import FeatureTypes_pb2

W, H = 640, 360
OUT = "App/AimSenseHead.mlmodel"


def set_image_input(builder):
    """Marca la entrada como imagen RGB. Los argumentos cambian entre versiones
    de coremltools (9.x usa image_scale; antes red_scale/green_scale/blue_scale)."""
    attempts = [
        dict(image_input_names=["image"], is_bgr=False, image_scale=1.0),
        dict(image_input_names=["image"], is_bgr=False, red_bias=0.0, green_bias=0.0,
             blue_bias=0.0, red_scale=1.0, green_scale=1.0, blue_scale=1.0),
        dict(image_input_names=["image"]),
    ]
    for kw in attempts:
        try:
            builder.set_pre_processing_parameters(**kw)
            return
        except Exception as e:
            print("preprocesado", list(kw), "->", e)


def main():
    print("coremltools", ct.__version__)
    inputs = [("image", datatypes.Array(3, H, W))]
    outputs = [("redness", datatypes.Array(1, H, W))]
    # Constructor por defecto: el mapeo de formas que espera la convolución 1x1.
    builder = NeuralNetworkBuilder(inputs, outputs)
    set_image_input(builder)

    w = np.array([2.0, -1.0, -1.0], dtype=np.float32).reshape(1, 3, 1, 1)
    b = np.zeros(1, dtype=np.float32)
    builder.add_convolution(
        name="red", kernel_channels=3, output_channels=1,
        height=1, width=1, stride_height=1, stride_width=1,
        border_mode="valid", groups=1, W=w, b=b, has_bias=True,
        input_name="image", output_name="red_raw")
    builder.add_activation(
        name="scale", non_linearity="LINEAR", params=[0.004, -0.6],
        input_name="red_raw", output_name="scaled")
    builder.add_activation(
        name="relu", non_linearity="RELU",
        input_name="scaled", output_name="redness")

    spec = builder.spec
    # Entrada como imagen RGB (si coremltools no la marcó con el preprocesado).
    inp = spec.description.input[0]
    if inp.type.WhichOneof("Type") != "imageType":
        inp.type.imageType.colorSpace = FeatureTypes_pb2.ImageFeatureType.RGB
        inp.type.imageType.width = W
        inp.type.imageType.height = H
    # Salida en float32 (la mitad de memoria que float64).
    spec.description.output[0].type.multiArrayType.dataType = \
        FeatureTypes_pb2.ArrayFeatureType.FLOAT32
    spec.description.metadata.shortDescription = "AimSenseHead: mapa de rojez 640x360"
    spec.description.metadata.author = "AimSense"
    spec.description.metadata.versionString = "1.0"
    model = MLModel(spec)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    model.save(OUT)
    s = model.get_spec()
    print("entradas:", [(i.name, str(i.type).replace("\n", " ")) for i in s.description.input])
    print("salidas:", [(o.name, str(o.type).replace("\n", " ")) for o in s.description.output])
    print("Generado:", OUT, os.path.getsize(OUT), "bytes")


if __name__ == "__main__":
    main()
