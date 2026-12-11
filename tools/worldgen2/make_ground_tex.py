#!/usr/bin/env python3
"""Writes the natural ground textures of the Dead Acres 2 terrain shader (assets/world2/terrain2.gdshader):
    assets/world2/tex/rock_face.png   broken rock (cut faces, steep ground): angular blocks, cracks, grey-brown tones
    assets/world2/tex/soil.png        bare earth with grit, pebbles and clods (banks, cuts, creek margins)
Tileable, deterministic (fixed seeds). Run once, then import:
    python3 tools/worldgen2/make_ground_tex.py && godot --headless --path . --import
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "world2", "tex")


def value_noise(n, cells, seed, octaves=4):
    r = np.random.default_rng(seed)
    out = np.zeros((n, n))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        c = cells * (2 ** o)
        g = r.random((c, c))
        xs = np.arange(n) * c / n
        i0 = np.floor(xs).astype(int) % c
        i1 = (i0 + 1) % c
        t = xs - np.floor(xs)
        t = t * t * (3 - 2 * t)
        a = g[i0][:, i0] * (1 - t)[None, :] + g[i0][:, i1] * t[None, :]
        b = g[i1][:, i0] * (1 - t)[None, :] + g[i1][:, i1] * t[None, :]
        out += (a * (1 - t)[:, None] + b * t[:, None]) * amp
        tot += amp
        amp *= 0.5
    return out / tot


def worley(n, npts, seed):
    """Tileable F1 / F2 distances and the nearest cell id, shape (n, n)."""
    r = np.random.default_rng(seed)
    pts = r.random((npts, 2))
    ys, xs = np.mgrid[0:n, 0:n] / n
    f1 = np.full((n, n), 9.0)
    f2 = np.full((n, n), 9.0)
    idx = np.zeros((n, n), int)
    for k, (px, py) in enumerate(pts):
        dx = np.abs(xs - px)
        dx = np.minimum(dx, 1 - dx)
        dy = np.abs(ys - py)
        dy = np.minimum(dy, 1 - dy)
        d = np.sqrt(dx * dx * 1.0 + dy * dy * 1.6)   # blocks a bit wider than tall (bedding)
        closer = d < f1
        f2 = np.where(closer, f1, np.minimum(f2, d))
        idx = np.where(closer, k, idx)
        f1 = np.where(closer, d, f1)
    return f1, f2, idx


def save(name, arr):
    Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").save(os.path.join(OUT, name + ".png"))
    print("wrote", name)


def rock_face(n=512, seed=31):
    """Weathered rock / shale in a road cut: faint bedding bands, broken (not continuous) fractures, lichen."""
    r = np.random.default_rng(seed)
    f1, f2, idx = worley(n, 46, seed)
    tones = r.uniform(0.86, 1.08, 46)
    nz = value_noise(n, 10, seed + 1, 6)
    nz2 = value_noise(n, 30, seed + 5, 3)
    fine = r.random((n, n))
    ys = np.mgrid[0:n, 0:n][0] / n
    strata = 0.92 + 0.08 * np.sin((ys * 9.0 + nz * 1.6) * 2 * np.pi)
    crack_on = value_noise(n, 6, seed + 6, 2) > 0.5                 # fractures only in places
    edge = np.clip((f2 - f1) * n / 3.0, 0, 1)
    crack = np.where(crack_on, 0.55 + 0.45 * edge, 1.0)
    t = (0.72 + 0.4 * nz) * (0.9 + 0.1 * tones[idx]) * strata * crack + 0.06 * (nz2 - 0.5) + 0.05 * (fine - 0.5)
    col = np.array([128, 122, 110], float)[None, None, :] * t[..., None]
    lich = value_noise(n, 20, seed + 3, 3) > 0.7
    col[lich] = col[lich] * 0.75 + np.array([104, 108, 80]) * 0.25
    save("rock_face", col)


def soil(n=512, seed=32):
    r = np.random.default_rng(seed)
    nz = value_noise(n, 8, seed, 5)
    nz2 = value_noise(n, 40, seed + 1, 2)
    fine = r.random((n, n))
    sh = 0.72 + 0.3 * nz + 0.1 * (nz2 - 0.5) + 0.1 * (fine - 0.5)
    col = np.array([122, 100, 78], float)[None, None, :] * sh[..., None]
    # pebbles: small light / dark grains, and a few clods
    peb = value_noise(n, 96, seed + 2, 1)
    light = peb > 0.78
    dark = peb < 0.2
    col[light] = col[light] * 0.45 + np.array([170, 160, 142]) * 0.55
    col[dark] = col[dark] * 0.7
    clod = value_noise(n, 24, seed + 4, 2)
    col *= (1.0 - 0.18 * np.clip((clod - 0.62) * 6, 0, 1))[..., None]
    save("soil", col)


if __name__ == "__main__":
    rock_face()
    soil()
