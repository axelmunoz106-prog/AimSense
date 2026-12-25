from ultralytics import YOLO

m = YOLO("runs/detect/train/weights/best.pt")
p = m.export(format="coreml", nms=True, int8=True, imgsz=640)
print("Generado:", p)
print("Verifica en Xcode que las salidas se llamen 'confidence' y 'coordinates'.")
