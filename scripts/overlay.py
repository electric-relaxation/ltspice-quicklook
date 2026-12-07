#!/usr/bin/env python3
"""Registers our render onto an LTspice screenshot and writes a difference overlay.

usage: scripts/overlay.py <path/to/file.asc> [...]
  reads   Fixtures/reference/<name>.png  (captured with scripts/ltspice-snap.sh)
  writes  Fixtures/out/<name>-overlay.png: LTspice-only ink in red, ours-only in cyan, shared ink in black.

Registration uses the drawn geometry (blue wires/symbols): its bounding box in the screenshot is matched to
the geometry bounds ltrender reports, then refined with a small search that maximizes overlap.
"""
import json
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
LTRENDER = Path.home() / "Library/Developer/LTspiceQuickLook/spm/release/ltrender"
CHROME = 176  # window title bar + tabs + toolbar, in screenshot pixels


def ink_masks(rgb):
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    geometry = (b > 200) & (r < 110) & (g < 110)
    ink = (np.abs(rgb - 192).sum(axis=2) > 60)
    return geometry, ink


def bbox(mask):
    ys, xs = np.nonzero(mask)
    return np.array([xs.min(), ys.min(), xs.max() + 1, ys.max() + 1], float)


def render(asc, zoom, out):
    info = subprocess.run([str(LTRENDER), str(asc), "-o", str(out), "--zoom", str(zoom), "--scale", "2", "--info"],
                          check=True, capture_output=True, text=True).stdout
    subprocess.run([str(LTRENDER), str(asc), "-o", str(out), "--zoom", str(zoom), "--scale", "2"],
                   check=True, capture_output=True)
    return json.loads(info.strip().splitlines()[-1])


for arg in sys.argv[1:]:
    asc = Path(arg).resolve()
    name = asc.stem
    ref = np.array(Image.open(ROOT / "Fixtures/reference" / f"{name}.png").convert("RGB")).astype(int)
    ref[:CHROME] = 192
    ref_geometry, ref_ink = ink_masks(ref)
    rb = bbox(ref_geometry)

    tmp = ROOT / "Fixtures/out" / f"{name}-ours.png"
    info = render(asc, 1.0, tmp)
    g = np.array(info["geometry"])
    # px per unit in the screenshot (lines are ~2 px wide, so subtract one line width from the extent)
    estimate = np.mean([(rb[2] - rb[0] - 2) / (g[2] - g[0]), (rb[3] - rb[1] - 2) / (g[3] - g[1])])

    def attempt(scale):
        info = render(asc, scale / 2, tmp)
        ours = np.array(Image.open(tmp).convert("RGB")).astype(int)
        our_geometry, our_ink = ink_masks(ours)
        content = np.array(info["content"])
        # screenshot px = unit * scale + offset; our px = (unit - content.min) * scale
        offset = rb[:2] + 1 - g[:2] * scale
        h, w = our_geometry.shape

        def place(mask, dx, dy):
            canvas = np.zeros(ref_ink.shape, bool)
            ox = int(round(offset[0] + content[0] * scale + dx))
            oy = int(round(offset[1] + content[1] * scale + dy))
            y0, x0 = max(oy, 0), max(ox, 0)
            y1, x1 = min(oy + h, canvas.shape[0]), min(ox + w, canvas.shape[1])
            if y1 > y0 and x1 > x0:
                canvas[y0:y1, x0:x1] = mask[y0 - oy:y1 - oy, x0 - ox:x1 - ox]
            return canvas

        span = 4 + int(abs(scale - estimate) * max(g[2] - g[0], g[3] - g[1]))
        shifts = [(dx, dy) for dx in range(-span, span + 1, 1 if span <= 6 else 2)
                  for dy in range(-span, span + 1, 1 if span <= 6 else 2)]
        best = max(shifts, key=lambda d: (place(our_geometry, *d) & ref_geometry).sum())
        return (place(our_geometry, *best) & ref_geometry).sum(), scale, best, place, our_ink

    candidates = [attempt(estimate * f) for f in (0.97, 0.98, 0.99, 1.0, 1.01, 1.02, 1.03)]
    _, scale, best, place, our_ink = max(candidates, key=lambda c: c[0])
    placed = place(our_ink, *best)
    placed[:CHROME] = False
    out = np.full(ref.shape, 255, np.uint8)
    out[ref_ink & ~placed] = (220, 0, 0)
    out[placed & ~ref_ink] = (0, 170, 220)
    out[placed & ref_ink] = (0, 0, 0)
    path = ROOT / "Fixtures/out" / f"{name}-overlay.png"
    Image.fromarray(out[CHROME:]).save(path)
    shared = (placed & ref_ink).sum()
    print(f"{path.name}: {scale:.3f} px/unit, shift {best}, ink agreement "
          f"{shared / max(ref_ink.sum(), 1):.1%} of LTspice, {shared / max(placed.sum(), 1):.1%} of ours")
