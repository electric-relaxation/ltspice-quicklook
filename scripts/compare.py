#!/usr/bin/env python3
"""Side-by-side comparison: our render (left) vs LTspice screenshot (right), scaled to equal height.

usage: scripts/compare.py <name> [<name> ...]   (reads Fixtures/out/<name>.png and Fixtures/reference/<name>.png)
"""
import sys
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parent.parent
for name in sys.argv[1:]:
    ours = Image.open(root / "Fixtures/out" / f"{name}.png").convert("RGB")
    ref = Image.open(root / "Fixtures/reference" / f"{name}.png").convert("RGB")
    height = min(ours.height, ref.height, 1400)
    ours = ours.resize((round(ours.width * height / ours.height), height), Image.LANCZOS)
    ref = ref.resize((round(ref.width * height / ref.height), height), Image.LANCZOS)
    out = Image.new("RGB", (ours.width + ref.width + 20, height), (255, 0, 255))
    out.paste(ours, (0, 0))
    out.paste(ref, (ours.width + 20, 0))
    path = root / "Fixtures/out" / f"{name}-compare.png"
    out.save(path)
    print(path)
