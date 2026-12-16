#!/usr/bin/env python3
"""Bakes the blood textures used by scripts/zombies/zombie_gore.gd into assets/fx/.

    python3 tools/fx/make_blood_textures.py      (then: godot --headless --path . --import)

blood_splat_0..3.png  floor / body splatter: metaball blob + radial streaks + satellite droplets
blood_spray.png       directional spray for walls behind a hit (travels towards +x)
blood_pool.png        smooth puddle that spreads under a corpse
blood_mist.png        soft puff for the mist cloud of a hit
Deterministic (fixed seeds). Colour is baked dark red with a lighter rim; alpha carries the shape.
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "fx")


def _grid(w, h):
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    return x / w, y / h


def _field_add(f, x, y, cx, cy, r, aspect=1.0):
    # union of discs: f holds the coverage (1 inside, 0 outside, a pixel-wide ramp between)
    d = np.sqrt(((x - cx) ** 2) * aspect + (y - cy) ** 2)
    np.maximum(f, np.clip((r - d) / 0.004 + 0.5, 0.0, 1.0), out=f)


def _streak(f, x, y, cx, cy, ang, length, width, rng):
    # a tapered line of small metaballs from (cx, cy) outward, ending in a droplet
    n = int(14 + length * 60)
    for i in range(n):
        t = i / max(n - 1, 1)
        px = cx + np.cos(ang) * length * t
        py = cy + np.sin(ang) * length * t
        r = width * (1.0 - 0.75 * t) * rng.uniform(0.85, 1.1)
        _field_add(f, x, y, px, py, r)
    ex = cx + np.cos(ang) * length * 1.06
    ey = cy + np.sin(ang) * length * 1.06
    _field_add(f, x, y, ex, ey, width * rng.uniform(1.0, 1.6))


def _colourise(alpha, rng, w, h):
    x, y = _grid(w, h)
    noise = rng.normal(0.0, 1.0, (h // 8 + 1, w // 8 + 1)).astype(np.float32)
    noise = np.array(Image.fromarray(noise).resize((w, h), Image.BICUBIC))
    # thick (fully covered) areas are darker, thin rims a touch brighter / more saturated
    thick = np.clip((alpha - 0.5) * 2.0, 0.0, 1.0)
    r = 0.44 - 0.2 * thick + 0.04 * noise
    g = 0.02 + 0.015 * (1.0 - thick)
    b = 0.025 + 0.01 * (1.0 - thick)
    rgb = np.stack([np.clip(r, 0.12, 0.55), np.full_like(r, 0) + g, np.full_like(r, 0) + b], axis=-1)
    return rgb


def _save(name, alpha, rng):
    h, w = alpha.shape
    rgb = _colourise(alpha, rng, w, h)
    img = np.concatenate([rgb, alpha[..., None]], axis=-1)
    Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGBA").save(os.path.join(OUT, name))
    print("wrote", name)


def _alpha_from_field(f, blur=2.0):
    # a little blur + re-threshold melts touching discs into one organic, liquid outline
    from PIL import ImageFilter
    im = Image.fromarray((f * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(blur))
    g = np.asarray(im).astype(np.float32) / 255.0
    return np.clip((g - 0.45) / 0.12, 0.0, 1.0).astype(np.float32)


def splat(seed, size=256):
    rng = np.random.default_rng(seed)
    x, y = _grid(size, size)
    f = np.zeros((size, size), np.float32)
    # core blob: several overlapping balls near the centre
    for _ in range(rng.integers(6, 10)):
        a = rng.uniform(0, 2 * np.pi)
        d = rng.uniform(0.0, 0.09)
        _field_add(f, x, y, 0.5 + np.cos(a) * d, 0.5 + np.sin(a) * d, rng.uniform(0.07, 0.13))
    # radial streaks
    for _ in range(rng.integers(7, 14)):
        ang = rng.uniform(0, 2 * np.pi)
        _streak(f, x, y, 0.5, 0.5, ang, rng.uniform(0.18, 0.4), rng.uniform(0.012, 0.022), rng)
    # satellite droplets
    for _ in range(rng.integers(14, 26)):
        a = rng.uniform(0, 2 * np.pi)
        d = rng.uniform(0.2, 0.46)
        _field_add(f, x, y, 0.5 + np.cos(a) * d, 0.5 + np.sin(a) * d, rng.uniform(0.006, 0.016))
    alpha = _alpha_from_field(f)
    # keep it off the texture border
    edge = np.clip(np.minimum.reduce([x, y, 1 - x, 1 - y]) / 0.03, 0, 1)
    _save("blood_splat_%d.png" % seed, alpha * edge, rng)


def spray(size_w=512, size_h=256):
    rng = np.random.default_rng(77)
    x, y = _grid(size_w, size_h)
    f = np.zeros((size_h, size_w), np.float32)
    asp = (size_w / size_h) ** 2   # keep balls round in pixel space
    # impact blob on the left, droplets and streaks fanning out to the right (travel direction)
    for _ in range(5):
        _field_add(f, x * (size_w / size_h), y, 0.3 + rng.uniform(-0.04, 0.04), 0.5 + rng.uniform(-0.05, 0.05), rng.uniform(0.07, 0.11))
    for _ in range(40):
        ang = rng.normal(0.0, 0.35)
        length = rng.uniform(0.3, 1.45)
        _streak(f, x * (size_w / size_h), y, 0.32, 0.5, ang, length, rng.uniform(0.008, 0.02), rng)
    for _ in range(70):
        t = rng.uniform(0.2, 1.0)
        px = 0.32 + t * 1.55
        py = 0.5 + rng.normal(0.0, 0.11 + 0.12 * t)
        _field_add(f, x * (size_w / size_h), y, px, py, rng.uniform(0.006, 0.016) * (1.2 - 0.6 * t))
    alpha = _alpha_from_field(f)
    edge = np.clip(np.minimum.reduce([x, y, 1 - x, 1 - y]) / 0.02, 0, 1)
    del asp
    _save("blood_spray.png", alpha * edge, rng)


def pool(size=256):
    # a puddle: one smooth irregular body with lobes, no streaks (spreads under a corpse)
    rng = np.random.default_rng(31)
    x, y = _grid(size, size)
    f = np.zeros((size, size), np.float32)
    _field_add(f, x, y, 0.5, 0.5, 0.26)
    for _ in range(16):
        a = rng.uniform(0, 2 * np.pi)
        d = rng.uniform(0.12, 0.3)
        _field_add(f, x, y, 0.5 + np.cos(a) * d, 0.5 + np.sin(a) * d, rng.uniform(0.05, 0.12))
    for _ in range(10):
        a = rng.uniform(0, 2 * np.pi)
        d = rng.uniform(0.36, 0.44)
        _field_add(f, x, y, 0.5 + np.cos(a) * d, 0.5 + np.sin(a) * d, rng.uniform(0.008, 0.02))
    alpha = _alpha_from_field(f, 4.0)
    edge = np.clip(np.minimum.reduce([x, y, 1 - x, 1 - y]) / 0.03, 0, 1)
    _save("blood_pool.png", alpha * edge, rng)


def mist(size=128):
    rng = np.random.default_rng(5)
    x, y = _grid(size, size)
    d = np.sqrt((x - 0.5) ** 2 + (y - 0.5) ** 2) / 0.5
    base = np.clip(1.0 - d, 0.0, 1.0) ** 1.6
    noise = rng.uniform(0, 1, (size // 8, size // 8)).astype(np.float32)
    noise = np.array(Image.fromarray(noise).resize((size, size), Image.BICUBIC))
    fine = rng.uniform(0, 1, (size // 3, size // 3)).astype(np.float32)
    fine = np.array(Image.fromarray(fine).resize((size, size), Image.BICUBIC))
    alpha = np.clip(base * (0.55 + 0.6 * noise + 0.25 * fine), 0, 1) * 0.85
    rgb = np.stack([np.full_like(alpha, 0.42), np.full_like(alpha, 0.03), np.full_like(alpha, 0.03)], axis=-1)
    img = np.concatenate([rgb, alpha[..., None]], axis=-1)
    Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGBA").save(os.path.join(OUT, "blood_mist.png"))
    print("wrote blood_mist.png")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for s in range(4):
        splat(s)
    spray()
    pool()
    mist()
