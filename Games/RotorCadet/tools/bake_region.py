#!/usr/bin/env python3
"""Bake a RotorCadet region: height, normal and ground-cover maps.

Reads data/regions/<id>.json (the layout) and writes three raw files next to it:
  <id>.height.bin  1024x1024 little-endian float16 heights (metres), row = z, column = x
  <id>.normal.bin  PNG (RGB8) of the surface normal, x/z in R/B, up in G
  <id>.cover.bin   PNG (RGBA8) ground cover: R forest, G meadow, B track/dirt, A sand-or-gravel
  <id>.meta.bin    JSON: heights worked out while baking (flats, pond levels)

Everything is deterministic: the noise uses an integer hash, not a random generator, so CI
and every computer bake the same island. The .bin names stop Godot importing them as
textures; the game reads them with FileAccess.

Shape of the land:
  1. "eroded" fractal noise (each octave is damped where the slope is already steep, which
     gives sharp ridges and smooth valleys, like real eroded hills);
  2. an island mask with a noisy coastline, mountains rising to the north;
  3. river valleys cut by water: flow accumulation (how much rain drains through each
     point) carves channels in proportion to flow and slope, then loose rock slides down
     slopes steeper than ~35 degrees (thermal erosion);
  4. the heliport, practice areas and pond are flattened or dug in, tracks are painted.

Usage: python3 tools/bake_region.py [region_id] [--preview out.png]
"""
from __future__ import annotations

import argparse
import io
import json
import math
import os
import sys
import time

import numpy as np

try:
    from PIL import Image
except ImportError:  # pragma: no cover
    Image = None

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


# ----------------------------------------------------------------------------- noise

def _hash2(ix: np.ndarray, iz: np.ndarray, seed: int) -> np.ndarray:
    """Integer hash of lattice coordinates -> float in [0, 1)."""
    h = (ix.astype(np.int64) * 374761393 + iz.astype(np.int64) * 668265263 + seed * 2147483647) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    h = h ^ (h >> 16)
    return (h & 0xFFFFFF).astype(np.float64) / float(0x1000000)


def value_noise_d(x: np.ndarray, z: np.ndarray, seed: int):
    """Value noise in [-1, 1] with its analytic gradient (quintic interpolation)."""
    ix = np.floor(x)
    iz = np.floor(z)
    fx = x - ix
    fz = z - iz
    ux = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
    uz = fz * fz * fz * (fz * (fz * 6 - 15) + 10)
    dux = 30 * fx * fx * (fx * (fx - 2) + 1)
    duz = 30 * fz * fz * (fz * (fz - 2) + 1)
    ix = ix.astype(np.int64)
    iz = iz.astype(np.int64)
    a = _hash2(ix, iz, seed) * 2 - 1
    b = _hash2(ix + 1, iz, seed) * 2 - 1
    c = _hash2(ix, iz + 1, seed) * 2 - 1
    d = _hash2(ix + 1, iz + 1, seed) * 2 - 1
    k1 = b - a
    k2 = c - a
    k3 = a - b - c + d
    n = a + k1 * ux + k2 * uz + k3 * ux * uz
    gx = dux * (k1 + k3 * uz)
    gz = duz * (k2 + k3 * ux)
    return n, gx, gz


def eroded_fbm(x, z, seed, octaves=8, lac=2.0, gain=0.5, damp=1.0):
    """Fractal noise where each octave is weakened by the slope gathered so far."""
    h = np.zeros_like(x)
    sx = np.zeros_like(x)
    sz = np.zeros_like(x)
    amp = 1.0
    f = 1.0
    # A rotation per octave hides the lattice.
    ca, sa = math.cos(0.6), math.sin(0.6)
    px, pz = x.copy(), z.copy()
    for o in range(octaves):
        n, gx, gz = value_noise_d(px * f, pz * f, seed + o * 101)
        sx += gx * amp * f
        sz += gz * amp * f
        h += amp * n / (1.0 + damp * (sx * sx + sz * sz))
        amp *= gain
        f *= lac
        px, pz = ca * px - sa * pz, sa * px + ca * pz
    return h


def fbm(x, z, seed, octaves=5, lac=2.0, gain=0.5):
    h = np.zeros_like(x)
    amp = 1.0
    f = 1.0
    for o in range(octaves):
        n, _, _ = value_noise_d(x * f, z * f, seed + 7 + o * 59)
        h += amp * n
        amp *= gain
        f *= lac
    return h


def smoothstep(e0, e1, v):
    t = np.clip((v - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# ----------------------------------------------------------------------------- erosion

_D8 = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def _shift(a: np.ndarray, dz: int, dx: int, fill: float) -> np.ndarray:
    """out[z, x] = a[z + dz, x + dx] (neighbour lookup) with edges filled."""
    out = np.full_like(a, fill)
    n = a.shape[0]
    zs = slice(max(0, -dz), n - max(0, dz))
    xs = slice(max(0, -dx), n - max(0, dx))
    zs2 = slice(max(0, dz), n - max(0, -dz))
    xs2 = slice(max(0, dx), n - max(0, -dx))
    out[zs, xs] = a[zs2, xs2]
    return out


def flow_accumulation(h: np.ndarray, cell: float, iters: int = 400):
    """Steepest-descent (D8) receivers and the area draining through each cell."""
    n = h.shape[0]
    best = np.zeros_like(h)
    rec = np.full(h.shape, -1, dtype=np.int8)
    for k, (dz, dx) in enumerate(_D8):
        nb = _shift(h, dz, dx, np.inf)
        dist = cell * (math.sqrt(2) if dz and dx else 1.0)
        s = (h - nb) / dist
        better = s > best
        best = np.where(better, s, best)
        rec = np.where(better, np.int8(k), rec)
    acc = np.ones_like(h)
    # Each cell passes its water to its receiver; repeat until the longest path is covered.
    for _ in range(iters):
        new = np.ones_like(h)
        for k, (dz, dx) in enumerate(_D8):
            # Cells whose receiver is k send to (z+dz, x+dx): gather at the receiver.
            src = np.where(rec == k, acc, 0.0)
            new += _shift(src, -dz, -dx, 0.0)
        if np.allclose(new, acc, rtol=1e-4):
            acc = new
            break
        acc = new
    return acc, best


def thermal(h: np.ndarray, cell: float, talus_deg: float = 34.0, iters: int = 30, rate: float = 0.35):
    lim = math.tan(math.radians(talus_deg)) * cell
    for _ in range(iters):
        delta = np.zeros_like(h)
        for dz, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            nb = _shift(h, dz, dx, np.nan)
            nb = np.where(np.isnan(nb), h, nb)
            d = h - nb - lim
            move = np.where(d > 0, d * rate * 0.25, 0.0)
            delta -= move
            delta += _shift(move, -dz, -dx, 0.0)
        h = h + delta
    return h


def resize(a: np.ndarray, n: int) -> np.ndarray:
    """Bilinear resize of a square array."""
    m = a.shape[0]
    if m == n:
        return a.copy()
    src = (np.arange(n) + 0.5) * (m / n) - 0.5
    src = np.clip(src, 0, m - 1)
    i0 = np.floor(src).astype(int)
    i1 = np.minimum(i0 + 1, m - 1)
    t = src - i0
    rows = a[i0, :] * (1 - t)[:, None] + a[i1, :] * t[:, None]
    return rows[:, i0] * (1 - t)[None, :] + rows[:, i1] * t[None, :]


# ----------------------------------------------------------------------------- shapes

def dist_to_polyline(px, pz, pts):
    best = np.full(px.shape, np.inf)
    for (ax, az), (bx, bz) in zip(pts[:-1], pts[1:]):
        vx, vz = bx - ax, bz - az
        ll = vx * vx + vz * vz
        t = np.clip(((px - ax) * vx + (pz - az) * vz) / max(ll, 1e-6), 0, 1)
        dx = px - (ax + t * vx)
        dz = pz - (az + t * vz)
        best = np.minimum(best, np.sqrt(dx * dx + dz * dz))
    return best


def bake(layout: dict, verbose=True):
    t0 = time.time()
    n = int(layout["samples"])
    size = float(layout["size_m"])
    cell = size / n
    seed = int(layout.get("seed", 1))
    half = size * 0.5
    coords = (np.arange(n) + 0.5) * cell - half
    X, Z = np.meshgrid(coords, coords)            # X[z, x], Z[z, x]

    # --- island mask with a noisy coast; mountains towards the north (negative z)
    r = np.sqrt((X / (half * 0.86)) ** 2 + (Z / (half * 0.80)) ** 2)
    coast_noise = fbm(X / 900.0, Z / 900.0, seed + 3, octaves=4) * 0.16
    land = smoothstep(1.02, 0.78, r + coast_noise)
    north = smoothstep(-200.0, -2100.0, Z) * smoothstep(1.0, 0.55, r + coast_noise * 0.5)

    hills = eroded_fbm(X / 1500.0, Z / 1500.0, seed, octaves=8, damp=1.2)
    hills = (hills + 0.6) * 0.5
    mount = eroded_fbm(X / 1100.0 + 13.1, Z / 1100.0 - 7.7, seed + 17, octaves=9, damp=1.6)
    mount = np.maximum(mount + 0.35, 0.0) ** 1.35
    low = fbm(X / 600.0, Z / 600.0, seed + 29, octaves=4)

    h = 34.0 + 70.0 * hills + 7.0 * low
    h += north * (180.0 + 520.0 * mount)
    # The sea: land drops under water past the coast.
    h = h * land + (-22.0 + 8.0 * low) * (1.0 - land)
    # Gentle beaches: flatten the band just above sea level.
    beach = smoothstep(0.0, 9.0, h) * (1.0 - smoothstep(9.0, 22.0, h))
    h = h - beach * (h - np.clip(h, 0.4, 6.0)) * 0.6
    if verbose:
        print(f"  base shape {time.time() - t0:.1f}s  min {h.min():.0f} max {h.max():.0f}")

    # --- fluvial erosion on a 512 grid (rivers and gullies), then back to full size
    m = n // 2
    hc = resize(h, m)
    cellc = size / m
    carve_total = np.zeros_like(hc)
    for it in range(10):
        acc, slope = flow_accumulation(hc, cellc, iters=250)
        area = acc * cellc * cellc
        k = 2.6e-3
        carve = k * np.sqrt(area) * np.minimum(slope, 1.2) * (hc > 1.0)
        carve = np.minimum(carve, 6.0)
        hc = hc - carve
        carve_total += carve
        hc = thermal(hc, cellc, 36.0, iters=3, rate=0.4)
    acc_c = acc
    h = h - resize(carve_total, n)
    h = thermal(h, cell, 35.0, iters=20, rate=0.3)
    flow = resize(acc_c, n)
    if verbose:
        print(f"  erosion    {time.time() - t0:.1f}s  carve max {carve_total.max():.1f} m")

    # --- flattened places: heliport, practice areas, hilltop pad
    flats = [dict(layout["heliport"], id="heliport")] + [dict(f) for f in layout.get("flats", [])]
    for fl in flats:
        if fl.get("h") is None:
            # "auto": the average ground height over the flat area, so it sits naturally.
            d = np.sqrt((X - fl["x"]) ** 2 + (Z - fl["z"]) ** 2)
            fl["h"] = float(h[d < fl.get("r", 30.0)].mean())
            print(f"  flat {fl['id']}: {fl['h']:.1f} m")
        d = np.sqrt((X - fl["x"]) ** 2 + (Z - fl["z"]) ** 2)
        w = smoothstep(fl["blend_r"], fl.get("flat_r", fl.get("r", 30.0)), d)
        h = h * (1.0 - w) + fl["h"] * w
    # --- ponds: a bowl below the water level, with a shelving shore
    meta = {"flats": {fl["id"]: round(fl["h"], 3) for fl in flats}, "ponds": {}}
    for p in [dict(q) for q in layout.get("ponds", [])]:
        d = np.sqrt((X - p["x"]) ** 2 + (Z - p["z"]) ** 2)
        if p.get("level") is None:
            # "auto": just under the lowest ground around the rim, so it holds water.
            ring = (d > p["r"] * 0.9) & (d < p["r"] * 1.3)
            p["level"] = float(np.percentile(h[ring], 20)) - 1.2
        meta["ponds"][p["id"]] = round(p["level"], 3)
        print(f"  pond {p['id']}: water at {p['level']:.1f} m")
        wob = fbm(X / 80.0, Z / 80.0, seed + 41, octaves=3) * 18.0
        rr = d + wob
        bowl = p["level"] - p["depth"] * smoothstep(p["r"], p["r"] * 0.35, rr)
        shore = smoothstep(p["r"] * 1.9, p["r"] * 1.0, rr)
        target = np.where(rr < p["r"], bowl, p["level"] + 0.6 + (h - p["level"] - 0.6) * (1 - shore))
        h = np.where(rr < p["r"] * 1.9, np.minimum(h, target) * shore + h * (1 - shore), h)
    # --- tracks: slightly sunk, smoothed lines
    track_d = np.full(h.shape, np.inf)
    for tr in layout.get("tracks", []):
        track_d = np.minimum(track_d, dist_to_polyline(X, Z, tr))
    on_track = smoothstep(7.0, 2.5, track_d)

    # Pin the flats again so the pads are exactly level after the other edits.
    for fl in flats:
        d = np.sqrt((X - fl["x"]) ** 2 + (Z - fl["z"]) ** 2)
        w = smoothstep(fl.get("flat_r", fl.get("r", 30.0)) * 1.05, fl.get("flat_r", fl.get("r", 30.0)) * 0.95, d)
        h = h * (1.0 - w) + fl["h"] * w

    # --- normals
    gz, gx = np.gradient(h, cell)
    nx, ny, nz = -gx, np.ones_like(h), -gz
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    nx, ny, nz = nx / ln, ny / ln, nz / ln
    slope_deg = np.degrees(np.arccos(np.clip(ny, -1, 1)))

    # --- cover
    sea = float(layout.get("sea_level", 0.0))
    patch = fbm(X / 380.0, Z / 380.0, seed + 61, octaves=5)
    patch2 = fbm(X / 140.0, Z / 140.0, seed + 67, octaves=4)
    near_port = np.sqrt(X * X + Z * Z)
    clear_port = smoothstep(260.0, 520.0, near_port)
    river = smoothstep(2.5e4, 1.2e5, flow * cell * cell)
    forest = smoothstep(-0.05, 0.25, patch + 0.35 * north - 0.15 + patch2 * 0.25)
    forest *= smoothstep(5.0, 18.0, h - sea) * (1 - smoothstep(560.0, 720.0, h))
    forest *= 1 - smoothstep(38.0, 48.0, slope_deg)
    forest *= clear_port * (1 - on_track) * (1 - river * 0.7)
    for p in layout.get("ponds", []):
        d = np.sqrt((X - p["x"]) ** 2 + (Z - p["z"]) ** 2)
        forest *= smoothstep(p["r"] * 1.1, p["r"] * 1.6, d)
    for fl in flats:
        d = np.sqrt((X - fl["x"]) ** 2 + (Z - fl["z"]) ** 2)
        forest *= smoothstep(fl.get("flat_r", fl.get("r", 30.0)) * 1.4, fl.get("blend_r", 60.0) * 1.1, d)
    meadow = smoothstep(-0.1, 0.35, -patch + 0.2 * patch2) * smoothstep(1.5, 6.0, h - sea)
    meadow *= (1 - smoothstep(20.0, 30.0, slope_deg)) * (1 - forest) * (1 - on_track)
    port_lawn = 1 - smoothstep(150.0, 260.0, near_port)
    meadow *= 1 - port_lawn
    dirt = np.maximum(on_track, river * smoothstep(30.0, 2.0, h - sea) * 0.0)
    dirt = np.maximum(dirt, smoothstep(0.55, 0.9, patch2) * smoothstep(26.0, 34.0, slope_deg) * 0.6)
    sand = smoothstep(4.5, 1.5, h - sea) * land                        # beaches
    gravel = river * (1 - sand)                                         # stream beds
    a_ch = np.clip(np.maximum(sand, gravel), 0, 1)
    cover = np.stack([forest, meadow, dirt, a_ch], axis=-1)
    cover = np.clip(cover * 255.0 + 0.5, 0, 255).astype(np.uint8)

    if verbose:
        print(f"  done       {time.time() - t0:.1f}s  height {h.min():.1f}..{h.max():.1f} m, forest {forest.mean() * 100:.0f}%")
    return h.astype(np.float32), np.stack([nx, ny, nz], axis=-1), cover, meta


def png_bytes(arr: np.ndarray, mode: str) -> bytes:
    if Image is None:
        raise SystemExit("Pillow is needed (pip install pillow)")
    buf = io.BytesIO()
    Image.fromarray(arr, mode).save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("region", nargs="?", default="training_field")
    ap.add_argument("--preview", help="also write a shaded preview PNG here")
    args = ap.parse_args()
    lay_path = os.path.join(ROOT, "data", "regions", args.region + ".json")
    with open(lay_path, encoding="utf-8") as f:
        layout = json.load(f)
    print(f"baking {args.region} ({layout['samples']}^2, {layout['size_m']:.0f} m)")
    h, nrm, cover, meta = bake(layout)
    out = os.path.join(ROOT, "data", "regions", args.region)
    with open(out + ".height.bin", "wb") as f:
        f.write(h.astype("<f2").tobytes())
    n8 = np.clip((nrm * 0.5 + 0.5) * 255.0 + 0.5, 0, 255).astype(np.uint8)
    with open(out + ".normal.bin", "wb") as f:
        f.write(png_bytes(n8, "RGB"))
    with open(out + ".cover.bin", "wb") as f:
        f.write(png_bytes(cover, "RGBA"))
    # Heights worked out while baking (flats and pond levels marked null in the layout).
    with open(out + ".meta.bin", "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=1)
    # Heights the game checks against (the pads must be where the layout says).
    hp = layout["heliport"]
    nn = h.shape[0]
    ix = int((hp["x"] + layout["size_m"] / 2) / layout["size_m"] * nn)
    iz = int((hp["z"] + layout["size_m"] / 2) / layout["size_m"] * nn)
    print(f"  heliport height {float(h[iz, ix]):.2f} m")
    for suffix in (".height.bin", ".normal.bin", ".cover.bin"):
        print(f"  wrote {os.path.relpath(out + suffix, ROOT)} {os.path.getsize(out + suffix) / 1e6:.2f} MB")
    if args.preview and Image is not None:
        light = np.clip(nrm[..., 0] * -0.5 + nrm[..., 1] * 0.8 + nrm[..., 2] * -0.3, 0, 1)
        col = np.zeros(h.shape + (3,))
        water = h < layout.get("sea_level", 0.0)
        base = np.stack([0.35 + 0.0 * h, 0.5 + 0.0 * h, 0.25 + 0.0 * h], -1)
        fc = cover[..., 0:1] / 255.0
        base = base * (1 - fc) + np.array([0.12, 0.28, 0.12]) * fc
        rock = (np.degrees(np.arccos(np.clip(nrm[..., 1], -1, 1))) > 32)[..., None]
        base = np.where(rock, np.array([0.45, 0.42, 0.4]), base)
        col = base * light[..., None]
        col = np.where(water[..., None], np.array([0.1, 0.25, 0.4]), col)
        for p in layout.get("ponds", []):
            pass
        Image.fromarray((np.clip(col, 0, 1) * 255).astype(np.uint8), "RGB").save(args.preview)
        print("  preview", args.preview)
    return 0


if __name__ == "__main__":
    sys.exit(main())
