"""Builds the "any car by name" recognizer (Option A).

Uses SigLIP ViT-B/16 (Google, Apache-2.0, via open_clip), an image-text model that scores how
well a photo matches a sentence. Every model in data/us_models.json (US models,
1992 to the current model year, from us-car-models-data, CC BY 4.0) becomes sentences like "a photo of a 2021-2025 Toyota Camry".
Their text embeddings are computed here; the phone only runs the image half and compares.

Outputs (in WAiNK/ML):
  CarCLIP.mlpackage    image -> 768-d unit embedding (int8 weights)
  car_text.bin         N x D float16 text embeddings (unit length)
  car_labels.json      {"dim": D, "scale": s, "labels": ["Make|Model|y0|y1", ...]}
"""
import json
import re
import os
import sys

import numpy as np
import torch

import timm.layers

timm.layers.set_fused_attn(False)  # plain attention ops convert cleanly to Core ML

import coremltools as ct
import open_clip
from coremltools.optimize.coreml import (OpLinearQuantizerConfig, OptimizationConfig,
                                         linear_quantize_weights)

ARCH, PRETRAINED = "ViT-B-16-SigLIP", "webli"
OUT = os.path.join("WAiNK", "ML")
BUCKET = 5  # years per label within one run of consecutive years
TEMPLATES = [
    "a photo of a {}.",
    "a photo of a {}, a type of car.",
    "a {} parked on the street.",
    "a close-up photo of a {}.",
]



def buckets(years):
    """Split sorted years into runs of consecutive years, then into <= BUCKET-year chunks."""
    runs, run = [], [years[0]]
    for y in years[1:]:
        if y == run[-1] + 1:
            run.append(y)
        else:
            runs.append(run)
            run = [y]
    runs.append(run)
    out = []
    for r in runs:
        # Chunk from the newest end so the current generation gets a full bucket.
        r = r[::-1]
        for i in range(0, len(r), BUCKET):
            chunk = sorted(r[i:i + BUCKET])
            out.append((chunk[0], chunk[-1]))
    return sorted(out)


# Variants that look the same from outside are merged into one name (so votes aren't split).
VARIANT = re.compile(
    r"\s+(regular cab|extended cab|crew cab|double cab|access cab|king cab|club cab|quad cab|mega cab|"
    r"supercab|supercrew|super cab|super crew|crewmax|xtracab|xtra cab|cab plus|"
    r"plug-in hybrid|hybrid|electric|ev|phev|e-hybrid|"
    r"1500 classic|classic|limited|sport|hatchback|sedan|coupe|convertible|wagon|cabriolet|"
    r"2500 hd|3500 hd|2500|3500|hd)$",
    re.I,
)
KEEP = {"model s", "model x", "model 3", "model y"}  # never shorten these
LATEST = 2026  # the source list thins out after 2024; still-sold models are extended to here


def base_name(model):
    name = model.strip()
    if name.lower() in KEEP:
        return name
    for _ in range(3):
        short = VARIANT.sub("", name).strip()
        if not short or short == name:
            break
        name = short
    return name


def labels_and_prompts():
    data = json.load(open(os.path.join("data", "us_models.json"), encoding="utf-8"))
    merged = {}
    for m in data["models"]:
        make = m["make"].strip()
        model = base_name(m["model"])
        key = (make.lower(), model.lower())
        years = set(m["years"])
        if max(years) >= 2024:
            years |= set(range(max(years) + 1, LATEST + 1))
        if key in merged:
            merged[key][2].update(years)
        else:
            merged[key] = [make, model, years]
    labels, names = [], []
    for make, model, years in merged.values():
        for y0, y1 in buckets(sorted(years)):
            yr = str(y0) if y0 == y1 else f"{y0}-{y1}"
            labels.append(f"{make}|{model}|{y0}|{y1}")
            names.append(f"{yr} {make} {model}")
    print(len(merged), "models after merging variants", flush=True)
    return labels, names


class Vision(torch.nn.Module):
    def __init__(self, visual, mean, std):
        super().__init__()
        self.visual = visual
        self.register_buffer("mean", torch.tensor(mean).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor(std).view(1, 3, 1, 1))

    def forward(self, x):
        f = self.visual((x - self.mean) / self.std)
        return f / f.norm(dim=-1, keepdim=True)


def main():
    os.makedirs(OUT, exist_ok=True)
    model, _, preprocess = open_clip.create_model_and_transforms(ARCH, pretrained=PRETRAINED)
    model.eval()
    tokenizer = open_clip.get_tokenizer(ARCH)
    size = model.visual.image_size if hasattr(model.visual, "image_size") else 224
    size = size[0] if isinstance(size, (tuple, list)) else int(size)
    norm = next(t for t in preprocess.transforms if t.__class__.__name__ == "Normalize")
    mean, std = list(norm.mean), list(norm.std)
    scale = float(model.logit_scale.exp().item())
    print("image size", size, "mean", mean, "std", std, "scale", scale, flush=True)

    # Text embeddings.
    labels, names = labels_and_prompts()
    print(len(labels), "labels", flush=True)
    dev = "mps" if torch.backends.mps.is_available() else "cpu"
    model.to(dev)
    embs = []
    with torch.no_grad():
        for i in range(0, len(names), 128):
            chunk = names[i:i + 128]
            acc = None
            for t in TEMPLATES:
                tok = tokenizer([t.format(n) for n in chunk]).to(dev)
                e = model.encode_text(tok).float()
                e = e / e.norm(dim=-1, keepdim=True)
                acc = e if acc is None else acc + e
            acc = acc / acc.norm(dim=-1, keepdim=True)
            embs.append(acc.cpu().numpy())
            if (i // 128) % 10 == 0:
                print(f"text {i}/{len(names)}", flush=True)
    text = np.concatenate(embs).astype(np.float16)
    text.tofile(os.path.join(OUT, "car_text.bin"))
    with open(os.path.join(OUT, "car_labels.json"), "w", encoding="utf-8") as f:
        json.dump({"dim": int(text.shape[1]), "scale": scale, "size": size, "labels": labels}, f)

    # Image encoder -> Core ML.
    model.to("cpu")
    vision = Vision(model.visual, mean, std).eval()
    example = torch.rand(1, 3, size, size)
    with torch.no_grad():
        traced = torch.jit.trace(vision, example)
    ml = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=example.shape, scale=1 / 255.0, color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="embedding")],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS17,
    )
    ml = linear_quantize_weights(ml, OptimizationConfig(global_config=OpLinearQuantizerConfig(mode="linear_symmetric")))
    ml.short_description = "SigLIP ViT-B/16 image encoder (Google, Apache-2.0) for WAiNK car matching."
    ml.save(os.path.join(OUT, "CarCLIP.mlpackage"))
    print("saved CarCLIP.mlpackage", flush=True)


if __name__ == "__main__":
    sys.exit(main())
