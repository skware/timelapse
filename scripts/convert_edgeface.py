#!/usr/bin/env python3
"""
Convertit EdgeFace-XS (github.com/otroshi/edgeface, licence BSD-3) en CoreML.

Le modèle attend un visage aligné 112x112 normalisé mean=std=0.5 ; la
normalisation est encodée dans le modèle CoreML via scale/bias, on peut donc
l'alimenter directement avec un CVPixelBuffer RGB.

Sortie : Timelapse/Resources/EdgeFace.mlpackage (embedding 512D).

Usage :
    git clone --depth 1 https://github.com/otroshi/edgeface /tmp/edgeface
    # (inspecter hubconf.py et backbones/ avant exécution)
    python3 -m venv .venv && .venv/bin/pip install torch coremltools timm
    .venv/bin/python convert_edgeface.py [chemin_repo_edgeface]
"""

import os
import sys

import torch
import coremltools as ct

MODEL_NAME = "edgeface_xs_gamma_06"
EDGEFACE_REPO = sys.argv[1] if len(sys.argv) > 1 else "/tmp/edgeface"
OUTPUT_PATH = os.path.join(
    os.path.dirname(__file__), "..", "Timelapse", "Resources", "EdgeFace.mlpackage"
)


def main():
    print(f"Chargement de {MODEL_NAME} depuis {EDGEFACE_REPO}...")
    sys.path.insert(0, EDGEFACE_REPO)
    from backbones import get_model  # code local inspecté (BSD-3)

    model = get_model(MODEL_NAME)
    checkpoint = os.path.join(EDGEFACE_REPO, "checkpoints", f"{MODEL_NAME}.pt")
    # weights_only=True : charge uniquement des tenseurs, aucun code pickle
    state_dict = torch.load(checkpoint, map_location="cpu", weights_only=True)
    model.load_state_dict(state_dict)
    model.eval()

    example = torch.rand(1, 3, 112, 112)
    # torch.jit.trace échoue sur edgenext (cast dynamique) → torch.export,
    # décomposé en dialecte ATEN comme l'exige coremltools.
    exported = torch.export.export(model, (example,)).run_decompositions({})

    print("Conversion CoreML...")
    # Normalisation (x - 0.5) / 0.5 sur des pixels [0,255] :
    # x_norm = x/255*2 - 1  =>  scale = 2/255, bias = -1
    mlmodel = ct.convert(
        exported,
        inputs=[
            ct.ImageType(
                name="face",
                shape=(1, 3, 112, 112),
                scale=2.0 / 255.0,
                bias=[-1.0, -1.0, -1.0],
                color_layout=ct.colorlayout.RGB,
            )
        ],
        outputs=[ct.TensorType(name="embedding")],
        compute_units=ct.ComputeUnit.ALL,
        minimum_deployment_target=ct.target.iOS17,
    )
    mlmodel.author = "EdgeFace (Idiap Research Institute) — BSD-3-Clause"
    mlmodel.short_description = (
        f"{MODEL_NAME}: embedding de visage 512D pour la reconnaissance. "
        "Entrée : visage aligné 112x112 (yeux ~ (0.34, 0.46)/(0.66, 0.46))."
    )

    os.makedirs(os.path.dirname(OUTPUT_PATH), exist_ok=True)
    mlmodel.save(OUTPUT_PATH)
    print(f"Sauvegardé : {OUTPUT_PATH}")

    # Vérification : la prédiction CoreML doit matcher PyTorch
    import numpy as np
    from PIL import Image

    rng = np.random.default_rng(42)
    pixels = rng.integers(0, 256, size=(112, 112, 3), dtype=np.uint8)
    image = Image.fromarray(pixels)

    coreml_out = mlmodel.predict({"face": image})["embedding"].flatten()

    tensor = torch.from_numpy(pixels).permute(2, 0, 1).float().unsqueeze(0)
    tensor = (tensor / 255.0 - 0.5) / 0.5
    with torch.no_grad():
        torch_out = model(tensor).numpy().flatten()

    cos = float(
        np.dot(coreml_out, torch_out)
        / (np.linalg.norm(coreml_out) * np.linalg.norm(torch_out))
    )
    print(f"Cosinus CoreML vs PyTorch : {cos:.6f}")
    assert cos > 0.999, f"Divergence CoreML/PyTorch (cos={cos})"
    print("OK — conversion validée.")


if __name__ == "__main__":
    main()
