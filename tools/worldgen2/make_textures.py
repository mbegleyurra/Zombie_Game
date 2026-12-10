#!/usr/bin/env python3
"""Writes the tileable surface textures of the Dead Acres 2 world to assets/world2/tex/*.png.

Deterministic (fixed seeds). Neutral-toned where a material tints them (plaster, siding, tiles, carpet, paint), so one
texture serves several colours. Run once (the PNGs and their .import files are committed); the Godot bake
(tools/bake_world2.gd) only references them:
    python3 tools/worldgen2/make_textures.py && godot --headless --path . --import
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "world2", "tex")


def rng(seed):
    return np.random.default_rng(seed)


def value_noise(n, cells, seed, octaves=4):
    """Tileable fractal value noise in 0..1, shape (n, n)."""
    r = rng(seed)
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
        layer = a * (1 - t)[:, None] + b * t[:, None]
        out += layer * amp
        tot += amp
        amp *= 0.5
    return out / tot


def save(name, arr):
    arr = np.clip(arr, 0, 255).astype(np.uint8)
    Image.fromarray(arr, "RGB").save(os.path.join(OUT, name + ".png"))
    print("wrote", name, arr.shape)


def rgb(base, shade):
    """base colour (3,) times per-pixel shade (n, n) -> (n, n, 3)."""
    return np.asarray(base, float)[None, None, :] * shade[:, :, None]


def brick(n=512, seed=1):
    # 2 m x 2 m: 30 courses of 6.7 cm, bricks 25 cm (+1 cm mortar) -> 8 per course
    r = rng(seed)
    img = np.zeros((n, n, 3))
    courses, per = 30, 8
    ch = n / courses
    cw = n / per
    noise = value_noise(n, 16, seed + 5, 3)
    y = np.arange(n)
    x = np.arange(n)
    for c in range(courses):
        y0, y1 = int(round(c * ch)), int(round((c + 1) * ch))
        off = (cw / 2) if c % 2 else 0
        for b in range(per + 1):
            x0 = int(round(b * cw - off))
            x1 = int(round((b + 1) * cw - off))
            col = np.array([150, 70, 52]) * (0.82 + 0.3 * r.random()) + r.normal(0, 6, 3)
            for xx in range(x0, x1):
                img[y0:y1, xx % n] = col
    mortar = np.zeros((n, n), bool)
    for c in range(courses + 1):
        yy = int(round(c * ch)) % n
        mortar[yy:yy + 2, :] = True
    for c in range(courses):
        y0, y1 = int(round(c * ch)), int(round((c + 1) * ch))
        off = (cw / 2) if c % 2 else 0
        for b in range(per + 1):
            xx = int(round(b * cw - off)) % n
            mortar[y0:y1, xx:xx + 2] = True
    img[mortar] = [158, 150, 140]
    img *= (0.85 + 0.3 * noise)[:, :, None]
    save("brick", img)


def plaster(n=256, seed=2):
    nz = value_noise(n, 8, seed, 5)
    fine = rng(seed).random((n, n))
    sh = 0.86 + 0.12 * nz + 0.04 * fine
    save("plaster", rgb([235, 232, 226], sh))


def paint(n=256, seed=3):
    nz = value_noise(n, 4, seed, 4)
    sh = 0.95 + 0.05 * nz
    save("paint", rgb([240, 238, 234], sh))


def concrete(n=512, seed=4):
    # 4 m tile, a panel joint every 2 m
    nz = value_noise(n, 8, seed, 5)
    fine = rng(seed).random((n, n))
    sh = 0.8 + 0.15 * nz + 0.06 * fine
    img = rgb([182, 180, 175], sh)
    for k in range(2):
        p = k * n // 2
        img[p:p + 2, :] *= 0.75
        img[:, p:p + 2] *= 0.75
    save("concrete", img)


def siding(n=256, seed=5):
    # 2 m tile: 10 clapboards of 20 cm, shadow line at the lower edge of each board
    nz = value_noise(n, 16, seed, 3)
    y = np.arange(n) % (n // 10)
    t = y / (n // 10)
    sh = 0.92 + 0.08 * t  # board gets lighter towards its lower edge (lap)
    sh = np.where(y >= (n // 10) - 2, 0.62, sh)
    sh2 = sh[:, None] * (0.95 + 0.05 * nz)
    save("siding", rgb([236, 236, 232], sh2))


def boards_vertical(n=256, seed=6):
    # 2 m tile: 8 vertical boards of 25 cm, dark gaps, wood grain
    r = rng(seed)
    nz = value_noise(n, 8, seed, 4)
    grain = value_noise(n, 32, seed + 1, 2)
    w = n // 8
    x = np.arange(n)
    board = x // w
    tone = (0.85 + 0.25 * r.random(8))[board]
    sh = tone[None, :] * (0.85 + 0.15 * grain.T) * (0.92 + 0.08 * nz)
    sh[:, (x % w) < 2] *= 0.45
    save("boards", rgb([225, 222, 215], sh))


def stone(n=512, seed=7):
    # 3 m tile of coursed ashlar: 10 courses of 30 cm, blocks 40-70 cm
    r = rng(seed)
    img = np.zeros((n, n, 3))
    nz = value_noise(n, 16, seed, 4)
    courses = 10
    ch = n // courses
    for c in range(courses):
        y0 = c * ch
        x = 0
        start = int(r.integers(0, n // 6))
        x = -start
        while x < n:
            w = int(n * (0.4 + 0.3 * r.random()) / 3.0)
            col = np.array([168, 160, 146]) * (0.82 + 0.28 * r.random())
            for xx in range(x, x + w):
                img[y0:y0 + ch, xx % n] = col
            img[y0:y0 + ch, (x + w - 2) % n] = [110, 105, 98]
            img[y0:y0 + ch, (x + w - 1) % n] = [110, 105, 98]
            x += w
        img[y0:y0 + 2, :] = [110, 105, 98]
    img *= (0.85 + 0.3 * nz)[:, :, None]
    save("stone", img)


def corrugated(n=256, seed=8):
    # 1 m tile: 13 ridges
    nz = value_noise(n, 8, seed, 4)
    x = np.arange(n)
    ridge = 0.8 + 0.2 * np.sin(x / n * 2 * np.pi * 13)
    sh = ridge[None, :] * (0.88 + 0.12 * nz)
    save("corrugated", rgb([200, 204, 208], sh))


def shingles(n=256, seed=9):
    # 2 m tile: 10 rows of 20 cm, tabs 33 cm offset per row
    r = rng(seed)
    nz = value_noise(n, 16, seed, 3)
    img = np.zeros((n, n))
    rows = 10
    rh = n // rows
    tw = int(n / 6)
    for row in range(rows):
        off = (tw // 2) * (row % 2)
        for t in range(-1, 7):
            v = 0.75 + 0.3 * r.random()
            x0 = t * tw + off
            for xx in range(x0, x0 + tw):
                img[row * rh:(row + 1) * rh, xx % n] = v
            img[row * rh:(row + 1) * rh, (x0) % n] = 0.4
        ys = np.arange(rh)
        img[row * rh:(row + 1) * rh, :] *= (0.7 + 0.3 * (ys / rh))[:, None]
    sh = img * (0.9 + 0.1 * nz)
    save("shingles", rgb([200, 200, 200], sh))


def metal_roof(n=256, seed=10):
    nz = value_noise(n, 8, seed, 4)
    x = np.arange(n)
    seam = np.where((x % (n // 4)) < 3, 0.7, 1.0)
    sh = seam[None, :] * (0.88 + 0.12 * nz)
    save("metal_roof", rgb([210, 210, 210], sh))


def asphalt(n=512, seed=11):
    nz = value_noise(n, 8, seed, 5)
    fine = rng(seed).random((n, n))
    sh = 0.78 + 0.12 * nz + 0.18 * (fine > 0.93) - 0.05 * (fine < 0.05)
    save("asphalt", rgb([86, 86, 88], sh))


def road(name, width_m, span_m, lines, seed, n=512):
    """UV texture: u = across the carriageway (0..1 over width_m), v = along it (one tile per span_m).
    lines: list of (centre_m from left edge, line width m, colour, dash (on_m, period_m) or None)."""
    nz = value_noise(n, 8, seed, 5)
    fine = rng(seed).random((n, n))
    sh = 0.78 + 0.12 * nz + 0.16 * (fine > 0.94)
    img = rgb([84, 84, 86], sh)
    u = (np.arange(n) + 0.5) / n * width_m
    v = (np.arange(n) + 0.5) / n * span_m
    for c, w, col, dash in lines:
        cols = np.abs(u - c) <= w / 2
        if dash is None:
            rows = np.ones(n, bool)
        else:
            rows = (v % dash[1]) < dash[0]
        mask = rows[:, None] & cols[None, :]
        paint = np.asarray(col, float)[None, None, :] * (0.9 + 0.1 * nz[:, :, None])
        img = np.where(mask[:, :, None], paint, img)
    save(name, img)


def sidewalk(n=512, seed=12):
    # 3 m tile: 1.5 m slabs
    nz = value_noise(n, 8, seed, 5)
    fine = rng(seed).random((n, n))
    r = rng(seed + 1)
    sh = 0.84 + 0.1 * nz + 0.05 * fine
    tone = 0.94 + 0.08 * r.random((2, 2))
    for i in range(2):
        for j in range(2):
            sh[i * n // 2:(i + 1) * n // 2, j * n // 2:(j + 1) * n // 2] *= tone[i, j]
    for k in range(2):
        p = k * n // 2
        sh[p:p + 3, :] *= 0.65
        sh[:, p:p + 3] *= 0.65
    save("sidewalk", rgb([196, 194, 188], sh))


def grass(n=512, seed=13):
    nz = value_noise(n, 6, seed, 5)
    nz2 = value_noise(n, 24, seed + 3, 3)
    fine = rng(seed).random((n, n))
    sh = 0.75 + 0.2 * nz + 0.1 * nz2 + 0.1 * (fine - 0.5)
    img = rgb([92, 132, 60], sh)
    img[..., 0] += 18 * (nz2 - 0.5)
    save("grass", img)


def dirt(n=512, seed=14):
    nz = value_noise(n, 8, seed, 5)
    fine = rng(seed).random((n, n))
    sh = 0.75 + 0.25 * nz + 0.12 * (fine - 0.5)
    save("dirt", rgb([128, 98, 70], sh))


def gravel(n=256, seed=15):
    nz = value_noise(n, 16, seed, 3)
    fine = rng(seed).random((n, n))
    pebbles = value_noise(n, 64, seed + 2, 1)
    sh = 0.7 + 0.2 * nz + 0.25 * (pebbles > 0.6) + 0.1 * (fine - 0.5)
    save("gravel", rgb([150, 142, 128], sh))


def wood_floor(n=256, seed=16):
    # 2 m tile: 13 planks of ~15 cm, staggered butt joints
    r = rng(seed)
    grain = value_noise(n, 32, seed, 2)
    img = np.zeros((n, n))
    planks = 13
    pw = n / planks
    for p in range(planks):
        x0, x1 = int(round(p * pw)), int(round((p + 1) * pw))
        cut = int(r.integers(0, n))
        a = 0.8 + 0.3 * r.random()
        b = 0.8 + 0.3 * r.random()
        img[:cut, x0:x1] = a
        img[cut:, x0:x1] = b
        img[cut:cut + 2, x0:x1] = 0.5
        img[:, x0:x0 + 2] = 0.5
    sh = img * (0.85 + 0.15 * grain.T)
    save("wood_floor", rgb([176, 128, 82], sh))


def tiles(n=256, seed=17):
    # 1.2 m tile: 4 x 4 squares of 30 cm
    nz = value_noise(n, 8, seed, 3)
    sh = 0.93 + 0.07 * nz
    q = n // 4
    for k in range(4):
        sh[k * q:k * q + 2, :] = 0.7
        sh[:, k * q:k * q + 2] = 0.7
    save("tiles", rgb([236, 236, 234], sh))


def checker(n=256, seed=18):
    nz = value_noise(n, 8, seed, 3)
    q = n // 4
    y, x = np.mgrid[0:n, 0:n]
    c = ((y // q + x // q) % 2).astype(float)
    sh = (0.18 + 0.75 * c) * (0.95 + 0.05 * nz)
    save("checker", rgb([240, 240, 236], sh))


def carpet(n=256, seed=19):
    nz = value_noise(n, 32, seed, 3)
    fine = rng(seed).random((n, n))
    sh = 0.85 + 0.1 * nz + 0.08 * fine
    save("carpet", rgb([220, 220, 220], sh))


def linoleum(n=256, seed=20):
    nz = value_noise(n, 8, seed, 4)
    fine = rng(seed).random((n, n))
    sh = 0.9 + 0.06 * nz + 0.08 * (fine > 0.97) - 0.06 * (fine < 0.03)
    save("linoleum", rgb([228, 228, 226], sh))


def roof_flat(n=256, seed=21):
    nz = value_noise(n, 16, seed, 4)
    fine = rng(seed).random((n, n))
    sh = 0.7 + 0.2 * nz + 0.2 * (fine - 0.5)
    save("roof_flat", rgb([110, 108, 104], sh))


def crop(name, base, seed, n=256):
    nz = value_noise(n, 16, seed, 4)
    fine = rng(seed).random((n, n))
    y = np.arange(n)
    stripes = 0.9 + 0.1 * np.sin(y / n * 2 * np.pi * 16)
    sh = (0.75 + 0.25 * nz + 0.1 * (fine - 0.5)) * stripes[:, None]
    save(name, rgb(base, sh))


def main():
    os.makedirs(OUT, exist_ok=True)
    brick()
    plaster()
    paint()
    concrete()
    siding()
    boards_vertical()
    stone()
    corrugated()
    shingles()
    metal_roof()
    asphalt()
    W, Y = [235, 235, 228], [222, 178, 40]
    # city avenue 12 m: 2.4 m parking strips (solid white), 3.6 m lanes, double yellow centre
    road("road_city", 12.0, 12.0, [(2.4, 0.12, W, None), (9.6, 0.12, W, None),
                                    (5.88, 0.12, Y, None), (6.12, 0.12, Y, None)], 31)
    # suburban street 8 m: no markings except a faint dashed centre
    road("road_suburb", 8.0, 12.0, [(4.0, 0.1, W, (3.0, 12.0))], 32)
    # country road 7 m: white edge lines, dashed yellow centre (3 m on / 9 m period)
    road("road_country", 7.0, 9.0, [(0.3, 0.12, W, None), (6.7, 0.12, W, None), (3.5, 0.12, Y, (3.0, 9.0))], 33)
    sidewalk()
    grass()
    dirt()
    gravel()
    wood_floor()
    tiles()
    checker()
    carpet()
    linoleum()
    roof_flat()
    crop("wheat", [214, 176, 92], 41)
    crop("corn", [92, 132, 52], 42)
    crop("plowed", [112, 84, 58], 43)


if __name__ == "__main__":
    main()
