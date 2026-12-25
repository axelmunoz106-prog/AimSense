"""Entrena el detector de cabezas con las etiquetas de labelImg (formato YOLO)."""
from ultralytics import YOLO

if __name__ == "__main__":
    model = YOLO("yolov8n.pt")
    model.train(
        data="data.yaml",
        imgsz=640,
        epochs=80,
        batch=16,
        single_cls=True,
        project="runs/detect",
        name="train",
    )
