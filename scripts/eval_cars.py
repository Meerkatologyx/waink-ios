"""Compares the recognizers on labelled photos from the Stanford Cars test set (cars up to 2012):
the VMMRdb classifier, the SigLIP name matcher, and the two blended at several weights.
It mirrors the app's logic (sum all years per make+model, then blend). Prints a table; never fails the build.
"""
import io
import json
import os
import random
import re
import sys
import urllib.request

import numpy as np
import timm
import torch
from PIL import Image

import open_clip

N = int(os.environ.get("EVAL_N", "300"))
ROWS = "https://datasets-server.huggingface.co/rows?dataset=tanganke/stanford_cars&config=default&split=test&offset={}&length=100"


def norm(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def fetch_json(url):
    with urllib.request.urlopen(url, timeout=60) as r:
        return json.loads(r.read())


def fetch_image(url):
    with urllib.request.urlopen(url, timeout=60) as r:
        return Image.open(io.BytesIO(r.read())).convert("RGB")


def main():
    random.seed(7)
    first = fetch_json(ROWS.format(0))
    names = first["features"][1]["type"]["names"]
    total = first["num_rows_total"]
    offsets = sorted(random.sample(range(0, total - 100, 100), k=max(1, N // 100)))
    samples = []
    for off in offsets:
        for row in fetch_json(ROWS.format(off))["rows"]:
            r = row["row"]
            samples.append((r["image"]["src"], names[r["label"]]))
    samples = samples[:N]
    print(f"{len(samples)} test photos", flush=True)

    # Recognizer 1: VMMRdb classifier (same labels the app uses).
    sys.path.insert(0, "scripts")
    from convert_model import clean  # noqa: E402
    import csv
    by_id = {}
    for r in csv.DictReader(open("model_work/class_mapping.csv", encoding="utf-8")):
        by_id.setdefault(int(r["global_class_id"]), r)
    vlabels = [clean(by_id[i]["make"], by_id[i]["model"], by_id[i]["class_name"]) for i in sorted(by_id)]
    vkeys = [norm(l.split("|")[0]) + "|" + norm(l.split("|")[1]) for l in vlabels]
    ckpt = torch.load("model_work/vehicle_classifier.pth", map_location="cpu", weights_only=True)
    vnet = timm.create_model("efficientnet_b4", pretrained=False, num_classes=len(vlabels))
    vnet.load_state_dict(ckpt["model_state"])
    vnet.eval()
    vmean = torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1)
    vstd = torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1)

    # Recognizer 2: SigLIP vs the NHTSA name list.
    meta = json.load(open("WAiNK/ML/car_labels.json", encoding="utf-8"))
    clabels = meta["labels"]
    text = np.fromfile("WAiNK/ML/car_text.bin", dtype=np.float16).astype(np.float32).reshape(len(clabels), meta["dim"])
    ckeys = [norm(l.split("|")[0]) + "|" + norm(l.split("|")[1]) for l in clabels]
    cmodel, _, preprocess = open_clip.create_model_and_transforms("ViT-B-16-SigLIP", pretrained="webli")
    cmodel.eval()

    makes = sorted({l.split("|")[0] for l in vlabels} | {l.split("|")[0] for l in clabels} | {"AM General"}, key=len, reverse=True)

    def truth(label):
        for mk in makes:
            if label.lower().startswith(mk.lower() + " "):
                return norm(mk), norm(label[len(mk):])
        return norm(label.split(" ")[0]), norm(label)

    weights = [0.0, 0.3, 0.5, 0.7, 1.0]  # weight on the VMMRdb classifier
    hits = {w: [0, 0] for w in weights}
    for k, (url, label) in enumerate(samples):
        try:
            img = fetch_image(url)
        except Exception:
            continue
        tmake, trest = truth(label)
        with torch.no_grad():
            x = torch.from_numpy(np.asarray(img.resize((380, 380), Image.BICUBIC), dtype=np.float32) / 255).permute(2, 0, 1)[None]
            vp = torch.softmax(vnet((x - vmean) / vstd), 1)[0].numpy()
            e = cmodel.encode_image(preprocess(img)[None]).float()
            e = (e / e.norm(dim=-1, keepdim=True))[0].numpy()
        logits = meta["scale"] * (text @ e)
        cp = np.exp(logits - logits.max())
        cp /= cp.sum()
        vsum, csum = {}, {}
        for key, p in zip(vkeys, vp):
            vsum[key] = vsum.get(key, 0) + float(p)
        for key, p in zip(ckeys, cp):
            csum[key] = csum.get(key, 0) + float(p)
        for w in weights:
            keys = set(vsum) | set(csum)
            best = max(keys, key=lambda q: w * vsum.get(q, 0) + (1 - w) * csum.get(q, 0))
            pmake, pmodel = best.split("|")
            if pmake == tmake or tmake.startswith(pmake) or pmake.startswith(tmake):
                hits[w][0] += 1
                if pmodel and (pmodel in trest or trest.startswith(pmodel[:4])):
                    hits[w][1] += 1
        if (k + 1) % 50 == 0:
            print(f"{k + 1} photos done", flush=True)

    n = len(samples)
    print("\nweight on VMMRdb | make right | make+model right")
    for w in weights:
        print(f"  {w:.1f}            | {hits[w][0] / n:6.1%}     | {hits[w][1] / n:6.1%}")
    best = max(weights, key=lambda w: (hits[w][1], hits[w][0]))
    print(f"BEST_WEIGHT={best}")
    # Stanford Cars stops at 2012, where the VMMRdb model is at home, so it would always win
    # here; cap its weight so newer cars (which only the name matcher knows) can still come through.
    blend = min(best, 0.6) if n >= 100 else 0.5
    meta["blend"] = blend
    meta["eval"] = {str(w): {"make": hits[w][0] / n, "model": hits[w][1] / n} for w in weights}
    with open("WAiNK/ML/car_labels.json", "w", encoding="utf-8") as f:
        json.dump(meta, f)
    print(f"app blend weight on VMMRdb set to {blend}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # evaluation must never break the build
        print("evaluation skipped:", exc)
