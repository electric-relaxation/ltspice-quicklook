#!/usr/bin/env python3
"""Traces the LT / ADI logos from LTspice screenshots into polygons (schematic units, centered on the TEXT anchor).

The captures come from Fixtures/calibration/logos/big-*.asc, whose symbols put 1-unit marker lines at known
corners so the screenshot's scale and origin can be recovered.

usage: scripts/trace_logo.py  →  prints Swift source for LTspiceKit/Sources/LTspiceKit/Render/Logos.swift
"""
import numpy as np
from PIL import Image
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def components(mask):
    """4-connected components → list of (pixel list)."""
    seen = np.zeros_like(mask, dtype=bool)
    out = []
    H, W = mask.shape
    for y, x in zip(*np.nonzero(mask)):
        if seen[y, x]:
            continue
        stack, pts = [(y, x)], []
        seen[y, x] = True
        while stack:
            cy, cx = stack.pop()
            pts.append((cy, cx))
            for ny, nx in ((cy + 1, cx), (cy - 1, cx), (cy, cx + 1), (cy, cx - 1)):
                if 0 <= ny < H and 0 <= nx < W and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    stack.append((ny, nx))
        out.append(pts)
    return out


def blur(a, sigma):
    """Separable Gaussian blur (smooths the staircase of LTspice's aliased logo edges)."""
    r = int(3 * sigma)
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k /= k.sum()
    a = np.apply_along_axis(lambda v: np.convolve(v, k, mode="same"), 0, a)
    return np.apply_along_axis(lambda v: np.convolve(v, k, mode="same"), 1, a)


def marching_squares(f):
    """Closed contours of f = 0 (f > 0 inside), in pixel-center coordinates (x, y)."""
    H, W = f.shape
    segs = {}

    def edge_point(a, b):
        # a, b: (y, x) grid points across which f changes sign
        fa, fb = f[a], f[b]
        t = fa / (fa - fb)
        return (a[1] + t * (b[1] - a[1]), a[0] + t * (b[0] - a[0]))

    for y in range(H - 1):
        for x in range(W - 1):
            tl, tr, br, bl = (y, x), (y, x + 1), (y + 1, x + 1), (y + 1, x)
            ins = [f[p] > 0 for p in (tl, tr, br, bl)]
            if all(ins) or not any(ins):
                continue
            edges = {"t": (tl, tr), "r": (tr, br), "b": (br, bl), "l": (bl, tl)}
            key = lambda e: (min(edges[e]), max(edges[e]))
            idx = sum(1 << i for i, v in enumerate(ins) if v)
            # segments oriented with inside on the left (in image coords)
            table = {
                1: [("l", "t")], 2: [("t", "r")], 3: [("l", "r")], 4: [("r", "b")],
                6: [("t", "b")], 7: [("l", "b")], 8: [("b", "l")], 9: [("b", "t")],
                11: [("b", "r")], 12: [("r", "l")], 13: [("r", "t")], 14: [("t", "l")],
            }
            if idx in (5, 10):
                center = (f[tl] + f[tr] + f[br] + f[bl]) / 4
                if idx == 5:
                    table[5] = [("l", "b"), ("r", "t")] if center > 0 else [("l", "t"), ("r", "b")]
                else:
                    table[10] = [("t", "l"), ("b", "r")] if center > 0 else [("t", "r"), ("b", "l")]
            for e0, e1 in table[idx]:
                k0, k1 = key(e0), key(e1)
                segs[k0] = (k1, edge_point(*edges[e0]))
    loops = []
    while segs:
        start, (nxt, pt) = segs.popitem()
        loop = [pt]
        cur = nxt
        while cur != start and cur in segs:
            nxt2, pt2 = segs.pop(cur)
            loop.append(pt2)
            cur = nxt2
        if len(loop) > 4:
            loops.append(loop)
    return loops


def simplify(points, eps):
    """Douglas–Peucker on a closed polygon."""
    pts = np.array(points)
    # split at the two farthest points
    i0 = 0
    i1 = int(np.argmax(np.linalg.norm(pts - pts[0], axis=1)))

    def dp(seq):
        if len(seq) < 3:
            return seq
        a, b = seq[0], seq[-1]
        ab = b - a
        n = np.linalg.norm(ab)
        if n == 0:
            d = np.linalg.norm(seq - a, axis=1)
        else:
            d = np.abs(ab[0] * (seq[:, 1] - a[1]) - ab[1] * (seq[:, 0] - a[0])) / n
        k = int(np.argmax(d))
        if d[k] > eps:
            left = dp(seq[: k + 1])
            right = dp(seq[k:])
            return np.vstack([left[:-1], right])
        return np.vstack([a, b])

    first = dp(pts[i0 : i1 + 1])
    second = dp(np.vstack([pts[i1:], pts[:1]]))
    return np.vstack([first[:-1], second[:-1]])


def trace(name, logo_alpha, marker_mask, marker_units):
    img = np.array(Image.open(ROOT / "Fixtures/reference" / f"{name}.png").convert("RGB")).astype(float)
    img[:180] = 192  # ignore window chrome
    markers = sorted((c for c in components(marker_mask(img)) if len(c) < 60), key=lambda c: np.mean([p[1] for p in c]))
    (m1, m2) = markers[0], markers[-1]
    c1 = np.mean(m1, axis=0)[::-1]
    c2 = np.mean(m2, axis=0)[::-1]
    u1, u2 = np.array(marker_units[0]), np.array(marker_units[1])
    scale = (c2 - c1) / (u2 - u1)
    origin = c1 - u1 * scale
    alpha = logo_alpha(img)
    for c in (m1, m2):
        for y, x in c:
            alpha[y, x] = 0
    loops = marching_squares(blur(alpha, 1.0) - 0.5)
    polys = []
    for loop in loops:
        units = (np.array(loop) - origin) / scale
        simple = simplify(units, 0.1)
        if len(simple) >= 3:
            polys.append(simple)
    return polys, scale


def swift_array(name, polys):
    lines = [f"    static let {name}: [[CGPoint]] = ["]
    for poly in polys:
        pts = ", ".join(f"p({x:.2f}, {y:.2f})" for x, y in poly)
        lines.append(f"        [{pts}],")
    lines.append("    ]")
    return "\n".join(lines)


lt, lt_scale = trace(
    "big-lt",
    lambda im: np.clip((192 - im[:, :, 1]) / (192 - 51), 0, 1) * (im[:, :, 0] > im[:, :, 2] + 40),
    lambda im: (im[:, :, 2] > 150) & (im[:, :, 0] < 120),
    [(-31.5, -17), (31.5, 17)],
)
adi, adi_scale = trace(
    "big-adi",
    lambda im: np.clip(1 - im[:, :, 0] / 192, 0, 1) * (im[:, :, 2] > im[:, :, 0] + 40),
    lambda im: (im[:, :, 2] > 150) & (im[:, :, 0] < 120),
    [(-53.5, -16), (53.5, 16)],
)
print("// Generated by scripts/trace_logo.py from LTspice screenshots; do not edit by hand.")
print("import CoreGraphics\n")
print("/// Logo outlines LTspice draws for symbol TEXT \"LT\" and \"ADI\" (schematic units, centered on the anchor).")
print("/// Fill with the even-odd rule.")
print("enum LogoOutlines {")
print("    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }\n")
print(swift_array("lt", lt))
print()
print(swift_array("adi", adi))
print("}")
import sys
print(f"// LT: {len(lt)} polygons, {sum(len(p) for p in lt)} points, scale {lt_scale}; "
      f"ADI: {len(adi)} polygons, {sum(len(p) for p in adi)} points, scale {adi_scale}", file=sys.stderr)
