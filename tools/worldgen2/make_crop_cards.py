#!/usr/bin/env python3
"""Writes the wheat stalk card texture of the Dead Acres 2 fields: assets/world2/tex/wheat_stalks.png.

RGBA, tiles horizontally (1 texture width = 1 m of crop row), v = 0 at the top of the card, 1 at the ground. Ripe
wheat: straw stems, ears with grain rows and short awns at 0.7 .. 0.95 of the card height, a few leaves low down;
alpha is cut out round every stalk (the field shader alpha-scissors it). Deterministic (fixed seed). Run once:
    python3 tools/worldgen2/make_crop_cards.py && godot --headless --path . --import
"""
import os
import numpy as np
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "world2", "tex")
W, H = 512, 512        # final size
SS = 2                 # supersampling


def wheat(seed=77, stalks=58):
    r = np.random.default_rng(seed)
    w, h = W * SS, H * SS
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def col(base, var=14):
        c = [int(np.clip(b + r.integers(-var, var + 1), 0, 255)) for b in base]
        return tuple(c) + (255,)

    order = list(range(stalks))
    r.shuffle(order)
    for k in order:
        x = (k + r.random() * 0.9) / stalks * w
        top = h * r.uniform(0.04, 0.3)            # ear tip height (from the top)
        lean = r.uniform(-0.06, 0.06) * h
        ear_len = h * r.uniform(0.13, 0.18)
        ear_w = w * r.uniform(0.0085, 0.012)
        stem = col([196, 160, 92], 16)
        dark = col([150, 118, 62], 10)
        # stem: from the ground (slightly darker at the bottom) up to the ear base, gentle lean
        for xo in (0, -w, w):                    # wrap horizontally
            x0 = x + xo
            pts = []
            for i in range(9):
                t = i / 8.0
                yy = h - t * (h - top - ear_len)
                xx = x0 + lean * t * t
                pts.append((xx, yy))
            d.line(pts[:4], fill=dark, width=int(3.6 * SS))
            d.line(pts[3:], fill=stem, width=int(3.0 * SS))
            # a leaf or two low on the stem
            for _ in range(r.integers(0, 2) + 1):
                ly = h - r.uniform(0.08, 0.4) * (h - top)
                lx = x0 + lean * ((h - ly) / h) ** 2
                side = 1 if r.random() < 0.5 else -1
                d.line([(lx, ly), (lx + side * w * 0.03, ly - h * 0.05), (lx + side * w * 0.045, ly - h * 0.03)],
                       fill=col([176, 150, 84], 12), width=int(2 * SS))
            # ear: a column of grain pairs, tapering to the tip, short awns above
            ex = x0 + lean
            ey0 = top + ear_len
            n = 9
            for g in range(n):
                t = g / (n - 1)
                gy = ey0 - t * ear_len
                gw = ear_w * (1.0 - 0.45 * t)
                gc = col([222, 184, 104], 16) if g % 2 == 0 else col([204, 166, 90], 14)
                for sgn in (-1, 1):
                    cx = ex + sgn * gw * 0.45
                    d.ellipse([cx - gw * 0.55, gy - ear_len / n * 0.9, cx + gw * 0.55, gy + ear_len / n * 0.4], fill=gc)
            for a in range(5):
                ax = ex + (a - 2) * ear_w * 0.3
                d.line([(ax, top + ear_len * 0.15), (ax + (a - 2) * w * 0.004, top - h * 0.05)],
                       fill=col([214, 186, 120], 10), width=max(1, int(1 * SS)))
    img = img.resize((W, H), Image.LANCZOS)
    a = np.array(img).astype(np.float32)
    # un-premultiply the edge colours (LANCZOS darkens them against the transparent black), keep alpha
    al = a[..., 3:4] / 255.0
    rgb = np.where(al > 0.02, a[..., :3] / np.maximum(al, 0.02), 0)
    # bleed colour into the transparent area so mipmaps do not fringe dark
    base = np.array([196, 160, 92], np.float32)
    rgb = np.where(al > 0.02, rgb, base)
    out = np.concatenate([np.clip(rgb, 0, 255), a[..., 3:4]], axis=-1).astype(np.uint8)
    Image.fromarray(out, "RGBA").save(os.path.join(OUT, "wheat_stalks.png"))
    print("wrote wheat_stalks.png", out.shape, "coverage %.2f" % (al > 0.5).mean())


if __name__ == "__main__":
    wheat()
