"""Converts the open vehicle classifier (EfficientNet-B4, 8,949 make/model/year classes,
trained on VMMRdb, MIT licence) from PyTorch to a Core ML package the app runs on-device.

https://huggingface.co/Jordo23/vehicle-classifier

Output: WAiNK/ML/VehicleClassifier.mlpackage, a classifier whose labels are
"Make|Model|Year|Body" (Body is a hint like SUV or CONVERTIBLE taken from the class name, or "").
"""
import csv
import os
import re
import sys
import urllib.request

import coremltools as ct
import timm
import torch

REPO = "https://huggingface.co/Jordo23/vehicle-classifier/resolve/7a0a0ee5584202b5eba858cf7464f5ca6b7341b3"
OUT = os.path.join("WAiNK", "ML", "VehicleClassifier.mlpackage")
WORK = "model_work"

# Dataset make names -> (proper make, prefix to strip from the model name)
MAKE_FIX = {
    "AM": ("AM General", "General "), "Am": ("AM General", "General "), "Amc": ("AMC", ""),
    "Alfa": ("Alfa Romeo", "Romeo "), "Aston": ("Aston Martin", "Martin "), "Can": ("Can-Am", "Am "),
    "Land": ("Land Rover", "Rover "), "Landrover": ("Land Rover", ""), "Mercedes": ("Mercedes-Benz", "Benz "),
    "Rollsroyce": ("Rolls-Royce", ""), "Bmw": ("BMW", ""), "Gmc": ("GMC", ""), "FIAT": ("Fiat", ""),
    "HUMMER": ("Hummer", ""), "INFINITI": ("Infiniti", ""), "Mini": ("MINI", ""), "smart": ("Smart", ""),
    "Mg": ("MG", ""),
}

BODY_WORDS = [
    ("crew cab", "TRUCK"), ("extended cab", "TRUCK"), ("regular cab", "TRUCK"), ("pickup", "TRUCK"),
    ("convertible", "CONVERTIBLE"), ("convertable", "CONVERTIBLE"), ("roadster", "CONVERTIBLE"),
    ("coupe", "COUPE"), ("sedan", "SEDAN"), ("wagon", "WAGON"), ("hatchback", "COMPACT"),
    ("suv", "SUV"), ("van", "VAN"), ("sut", "TRUCK"),
]
TRIMS = {"le", "se", "xle", "ce", "dx", "lx", "ex", "gl", "gls", "glx", "sl", "sle", "slt", "xl", "xlt"}


def fetch(name):
    os.makedirs(WORK, exist_ok=True)
    path = os.path.join(WORK, name)
    if not os.path.exists(path):
        print("downloading", name, flush=True)
        urllib.request.urlretrieve(f"{REPO}/{name}", path)
    return path


def clean(make, model, class_name):
    year = class_name.strip().split(" ")[-1]
    if not re.fullmatch(r"\d{4}", year):
        year = "0"
    make = make.strip()
    model = model.strip()
    if make in MAKE_FIX:
        proper, strip = MAKE_FIX[make]
        if strip and model.startswith(strip):
            model = model[len(strip):]
        make = proper
    body = ""
    low = " " + model.lower() + " "
    for word, kind in BODY_WORDS:
        if f" {word} " in low:
            body = body or kind
            low = low.replace(f" {word} ", " ")
    words = [w for w in low.split() if w]
    while len(words) > 1 and words[-1] in TRIMS:
        words.pop()
    # Rebuild with the original casing of the kept words.
    orig = {w.lower(): w for w in model.split()}
    model = " ".join(orig.get(w, w) for w in words) or model
    return f"{make}|{model}|{year}|{body}"


class Normalized(torch.nn.Module):
    """Takes 0..1 RGB, applies the ImageNet normalisation the model was trained with."""

    def __init__(self, net):
        super().__init__()
        self.net = net
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))

    def forward(self, x):
        return torch.softmax(self.net((x - self.mean) / self.std), dim=1)


def main():
    csv_path = fetch("class_mapping.csv")
    pth_path = fetch("vehicle_classifier.pth")

    with open(csv_path, newline="", encoding="utf-8") as f:
        by_id = {}
        for r in csv.DictReader(f):
            # The CSV lists class 106 twice; keep the first row for each id.
            by_id.setdefault(int(r["global_class_id"]), r)
    rows = [by_id[i] for i in sorted(by_id)]
    labels = [clean(r["make"], r["model"], r["class_name"]) for r in rows]
    assert len(labels) == 8949, len(labels)
    assert [int(r["global_class_id"]) for r in rows] == list(range(len(labels)))

    # weights_only=True: load plain tensors and dicts only, never run pickled code.
    ckpt = torch.load(pth_path, map_location="cpu", weights_only=True)
    state = ckpt["model_state"] if "model_state" in ckpt else ckpt
    net = timm.create_model("efficientnet_b4", pretrained=False, num_classes=len(labels))
    net.load_state_dict(state)
    model = Normalized(net).eval()

    example = torch.rand(1, 3, 380, 380)
    traced = torch.jit.trace(model, example)

    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=example.shape, scale=1 / 255.0,
                             color_layout=ct.colorlayout.RGB)],
        classifier_config=ct.ClassifierConfig(labels),
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS17,
    )
    mlmodel.short_description = "Vehicle make/model/year (VMMRdb, 8,949 classes). Model by Jordo23, MIT licence."
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    mlmodel.save(OUT)
    print("saved", OUT, flush=True)


if __name__ == "__main__":
    sys.exit(main())
