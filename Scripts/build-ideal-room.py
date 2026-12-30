#!/usr/bin/env python3
"""Builds the 7.1.4 virtual listening rooms for headphones (22ch BRIR), see ROOMS.

Reflections and decay both follow from one set of surfaces: image sources give the specular part up
to 80 ms after the direct sound, ray tracing with the same surfaces gives everything scattered and
everything later. There is no target decay time, reflected level or tonal correction above 400 Hz.
The direct sound is the KU100 response, only left/right averaged.

A gate (ray tracing against image sources with scattering off) runs before synthesis and stops the
build if it fails. Fixed seeds. --verify rebuilds in memory, compares with the files on disk and
checks them; it writes nothing. Run with python -I (it reads a downloaded zip).

Coordinates: x to the left, y to the front, z up. Azimuth is counterclockwise from the front.
"""
import argparse
import hashlib
import importlib.util
import io
import json
import os
import struct
import sys
import tempfile
import time
import zipfile
from concurrent.futures import ProcessPoolExecutor
from multiprocessing import get_context
from pathlib import Path

os.environ.setdefault("VECLIB_MAXIMUM_THREADS", "1")   # Stay out of the way of audio playback.
os.environ.setdefault("OMP_NUM_THREADS", "1")
sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent


def load_rooms():
    spec = importlib.util.spec_from_file_location("rooms", ROOT / "Scripts/build-virtual-rooms.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


vr = load_rooms()
np = vr.np
SR, C, FRAMES, DIRECT, N_FFT = vr.SR, vr.C, vr.FRAMES, vr.DIRECT, vr.N_FFT

# Standard and music share one room; only the distance of the speakers changes. The cinema room is
# larger with the speakers further away: more open through size and distance, not through a longer decay.
# Its ceiling absorbs more, so that the centre stays at least as clear as in the standard room.
ROOMS = {
    "standard": dict(name="Reference - Ideal", radius=2.0, out="reference-ideal", space="listening"),
    "music": dict(name="Studio - Ideal", radius=1.5, out="studio-ideal-3.12", space="listening"),
    "cinema": dict(name="Trial - Ideal Cinema", radius=2.5, out="ideal-cinema", space="cinema"),
    "large-music": dict(name="Trial - Ideal Large Studio", radius=1.5, out="ideal-large-studio", space="cinema"),
    "large-standard": dict(name="Trial - Ideal Large Reference", radius=2.0, out="ideal-large-reference", space="cinema"),
}
VERSION = "3.2"
ZIP = ROOT / "build/downloads/aalto-directivity-10255555/Genelec_8030B.zip"

# --- Room --------------------------------------------------------------------------------------

# Listening: 215 m3, 60 m2, 0.32 s. Cinema: 278 m3, 70 m2, 0.35 s. Proportions and mean decay
# (0.25 (V / 100 m3)^(1/3)) after ITU-R BS.1116-3 and EBU Tech 3276. The listener is 16 cm to the left of the centre line, so that the reflections of C and
# L+R differ between the ears while their level does not (octaves 125-4k within 0.8 dB).
TOP = 35.3
SPEAKERS = [(n, az, TOP if el else 0) for n, az, el, _ in vr.SPEAKERS]

BANDS = np.array([63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000], float)
ABSORPTION = {   # per octave, 16k = 8k. Wool: Miki model, 12 kPa s/m2, large surface.
    "rug": [.05, .08, .24, .57, .69, .71, .73, .73],
    "G": [.28, .58, .83, .90, .93, .95, .96, .96],         # 100 mm wool, 100 mm air gap
    "P100": [.17, .40, .70, .90, .94, .95, .96, .96],
    "P200": [.48, .73, .86, .90, .93, .95, .96, .96],
    "thin": [.45, .42, .21, .10, .08, .06, .06, .06],
    "wood": [.12, .10, .07, .06, .06, .06, .06, .06],
    "gypsum": [.20, .15, .10, .06, .04, .04, .05, .05],
    "QRD": [.22, .22, .26, .33, .23, .20, .21, .21],       # RPG QRD 734 data sheet, 63 and 8k held.
}
ABSORPTION = {k: np.array(v + v[-1:]) for k, v in ABSORPTION.items()}
SCATTER_QRD = np.array([.05, .06, .15, .45, .95, .88, .91, .91, .91])
SCATTER_FLAT = np.array([.05, .05, .05, .07, .10, .10, .10, .10, .10])
AIR_DB_PER_M = np.array([.0001, .0003, .0011, .002, .0047, .009, .03, .105, .36])
# Per wall, in the order 2 * axis + (far side): patches as (u0, u1, v0, v1, material) in metres, u and v
# being the two other axes in the order x, y, z; then what covers the rest, as shares of a mix.
# Diffusers at the first reflections of the side walls keep the space lateral; wool on the rear wall
# keeps the front speakers from returning from behind. No panel edge lies on a strong reflection point:
# the gate fails if one does.
SIDE = ([(3.3, 6.1, .65, 3.22, "QRD")], {"QRD": 11, "thin": 13.484})
CINEMA_SIDE = ([(3.25, 6.8, .65, 3.62, "QRD")], {"QRD": 12.2, "thin": 14.8565})
SPACES = {
    "listening": dict(size=[6.8, 8.8, 3.6], listener=[3.56, 4.6, 1.2], layout={
        "right": SIDE,
        "left": SIDE,
        "rear": ([(0, .95, 0, 3.6, "P200"), (5.85, 6.8, 0, 3.6, "P200"), (1.4, 5.4, .3, 3.35, "G")], {"thin": 1}),
        "front": ([(0, 1.25, 0, 3.6, "P200"), (5.55, 6.8, 0, 3.6, "P200"), (2.4, 4.4, 0, 2.4, "P100")], {"thin": 1}),
        "floor": ([(1.6, 5.2, 2.95, 6.25, "rug")], {"wood": 1}),
        "ceiling": ([(.7, 6.1, 1.8, 7.4, "G")], {"QRD": 8, "gypsum": 8, "thin": 8}),
    }),
    "cinema": dict(size=[7.4, 9.4, 4.0], listener=[3.86, 4.9, 1.2], layout={
        "right": CINEMA_SIDE,
        "left": CINEMA_SIDE,
        "rear": ([(0, 1.05, 0, 4.0, "P200"), (6.35, 7.4, 0, 4.0, "P200"), (1.3, 6.1, .3, 3.75, "G")], {"thin": 1}),
        "front": ([(0, 1.35, 0, 4.0, "P200"), (6.05, 7.4, 0, 4.0, "P200"), (2.6, 4.8, 0, 3.2, "P100")], {"thin": 1}),
        "floor": ([(1.7, 5.7, 3.1, 6.95, "rug")], {"wood": 1}),
        "ceiling": ([(.75, 6.65, 1.6, 8.2, "G")], {"QRD": 9, "P100": 9, "thin": 9}),
    }),
}
OTHER_AXES = [(1, 2), (0, 2), (0, 1)]


def patches():
    """One row per patch and per remaining wall area: name, area, absorption, scattering."""
    names, area, alpha, scatter, where = [], [], [], [], []
    for w, (wall, (rects, rest)) in enumerate(LAYOUT.items()):
        u, v = OTHER_AXES[w // 2]
        left = SIZE[u] * SIZE[v]
        rows = [((r[1] - r[0]) * (r[3] - r[2]), {r[4]: 1}, r[:4]) for r in rects]
        left -= sum(row[0] for row in rows)
        for size, mix, rect in [(left, rest, None)] + rows:
            total = sum(mix.values())
            where.append((w, rect, len(names)))
            names.append(f"{wall}: {'+'.join(mix)}")
            area.append(size)
            alpha.append(sum(q * ABSORPTION[m] for m, q in mix.items()) / total)
            scatter.append(sum(q * (SCATTER_QRD if m == "QRD" else SCATTER_FLAT) for m, q in mix.items()) / total)
    return names, np.array(area), np.array(alpha), np.array(scatter), where


def patch_at(wall, points):
    """Patch index for points (n, 3) on the given walls (n,)."""
    out = np.zeros(len(points), int)
    for w, rect, index in PATCH_AT:
        inside = wall == w
        if rect:
            u, v = OTHER_AXES[w // 2]
            inside = (inside & (points[:, u] >= rect[0]) & (points[:, u] <= rect[1])
                      & (points[:, v] >= rect[2]) & (points[:, v] <= rect[3]))
        out[inside] = index
    return out


# --- Model settings ----------------------------------------------------------------------------

EARLY_S = .080                                   # Image sources up to here, after the direct sound.
TAIL_S = .500
WORKERS = 4                                       # Speakers computed at the same time.
RAYS, RAY_CHUNK, RECEIVER_M = 600_000, 100_000, .30
RAY_SEED, NOISE_SEED = 7100, 7200
EDGES = np.concatenate([np.arange(0, 20, 1), np.arange(20, 500, 4), [500]]) / 1000.0   # seconds
HIGHPASS_HZ = 100.0
THIRDS = 1000.0 * 2.0 ** (np.arange(-17, 14) / 3.0)      # 20 Hz to 20 kHz
N_PATH, N_EARLY, N_SYN = 8192, 16384, 65536
FRAC_HALF = 32
OCT = slice(1, 8)                                        # 125 Hz to 8 kHz
GATE_SPEAKERS = ["C", "L", "Lrs", "Ltr"]
GROUPS = {"front L R C": [0, 1, 2], "side Ls Rs": [3, 4], "rear Lrs Rrs": [5, 6], "top x4": [7, 8, 9, 10]}


def use_room(key):
    global ROOM, NAME, RADIUS, SIZE, LISTENER, LAYOUT, PATCHES, AREA, ALPHA, SCATTER, PATCH_AT
    ROOM, NAME, RADIUS = key, ROOMS[key]["name"], ROOMS[key]["radius"]
    space = SPACES[ROOMS[key]["space"]]
    SIZE, LISTENER, LAYOUT = np.array(space["size"]), np.array(space["listener"]), space["layout"]
    PATCHES, AREA, ALPHA, SCATTER, PATCH_AT = patches()
    assert np.isclose(AREA.sum(), 2 * (SIZE[0] * SIZE[1] + SIZE[1] * SIZE[2] + SIZE[0] * SIZE[2]))


use_room("standard")


def db(p):
    return 10 * np.log10(np.maximum(p, 1e-30))


def cells():
    """Mirror-symmetric direction cells for the diffuse arrivals."""
    out = []
    for el in range(-84, 85, 12):
        n = max(2, 2 * int(round(15 * np.cos(np.radians(el)))))
        out += [vr.direction((k + .5) * 360 / n, el) for k in range(n)]
    return np.array(out)


CELLS = cells()


# --- Loudspeaker directivity -------------------------------------------------------------------

def read_float_wav(data):
    pos = 12
    while pos < len(data):
        cid, size = data[pos:pos + 4], struct.unpack("<I", data[pos + 4:pos + 8])[0]
        if cid == b"fmt ":
            fmt, nch, sr = struct.unpack("<HHI", data[pos + 8:pos + 16])
            assert (fmt, nch, sr) == (3, 1, SR)
        elif cid == b"data":
            return np.frombuffer(data[pos + 8:pos + 8 + size], "<f4").astype(float)
        pos += 8 + size + (size & 1)
    raise ValueError("no data chunk")


class Directivity:
    """Power relative to the axis, on a grid of elevation and |azimuth| (mirror average)."""

    def __init__(self):
        n = 32768
        f = np.fft.rfftfreq(n, 1 / SR)
        self.els, self.azs = np.arange(-80, 91, 10), np.arange(0, 181, 5)
        third = [(f >= c / 2 ** (1 / 6)) & (f < c * 2 ** (1 / 6)) for c in THIRDS]
        octv = [(f >= c / 2 ** .5) & (f < c * 2 ** .5) for c in BANDS]
        masks = np.array(third + octv, float)
        power = np.zeros((len(self.els), len(self.azs), len(masks)))
        digest = hashlib.sha256()
        with zipfile.ZipFile(ZIP) as z:
            for i, el in enumerate(self.els):
                for j, az in enumerate(self.azs):
                    both = []
                    for a in (az, (360 - az) % 360):
                        data = z.read(f"Genelec_8030B/Elevation {el}°/"
                                      f"Calibrated_Trimmed_IR_elevation_{el}°_azimuth_{a}°.wav")
                        digest.update(data)
                        both.append(abs(np.fft.rfft(read_float_wav(data), n)) ** 2)
                    power[i, j] = masks @ (0.5 * (both[0] + both[1]))
        rel = power / power[list(self.els).index(0), 0]
        held = int(np.argmin(abs(THIRDS - 63)))
        rel[..., :held] = rel[..., held:held + 1]        # Below 63 Hz: hold.
        self.third, self.octave = rel[..., :len(THIRDS)], rel[..., len(THIRDS):]
        self.digest = digest.hexdigest()

    def lookup(self, table, axis, u):
        """Bilinear. u: (n, 3) departure directions, axis: where the upright speaker points."""
        left = np.cross([0.0, 0, 1], axis)
        left /= np.linalg.norm(left)
        up = np.cross(axis, left)
        az = np.degrees(np.arctan2(u @ left, u @ axis))
        el = np.degrees(np.arcsin(np.clip(u @ up, -1, 1)))
        x = np.clip((el - self.els[0]) / 10, 0, len(self.els) - 1)
        y = np.clip(abs(az) / 5, 0, len(self.azs) - 1)
        i = np.minimum(x.astype(int), len(self.els) - 2)
        j = np.minimum(y.astype(int), len(self.azs) - 2)
        a, b = (x - i)[:, None], (y - j)[:, None]
        return ((1 - a) * (1 - b) * table[i, j] + a * (1 - b) * table[i + 1, j]
                + (1 - a) * b * table[i, j + 1] + a * b * table[i + 1, j + 1])


def source_of(index):
    _, az, el = SPEAKERS[index]
    u = vr.direction(float(az), float(el))
    return LISTENER + RADIUS * u, -u                     # position, axis (aims at the listener)


# --- Image sources -----------------------------------------------------------------------------

def fold(x):
    x = np.mod(x, 2 * SIZE)
    return np.where(x > SIZE, 2 * SIZE - x, x)


def wall_loss(count, path, wall, point, zone, reflect):
    """Log energy lost at the walls per path and octave. A reflection does not happen at a point: the
    material is averaged over the first Fresnel zone around it (zone None: the point only)."""
    if zone is None:
        per_bounce = np.log(reflect[patch_at(wall, fold(point))])
    else:
        n = 40
        rad, phi = np.sqrt((np.arange(n) + .5) / n), np.arange(n) * np.pi * (3 - np.sqrt(5))
        axes = np.array(OTHER_AXES)[wall // 2]
        rows = np.arange(len(path))
        per_bounce = np.zeros((len(path), len(BANDS)))
        for b in range(len(BANDS)):
            for x, y in zip(rad * np.cos(phi), rad * np.sin(phi)):
                at = point.copy()
                at[rows, axes[:, 0]] += zone[:, b] * x
                at[rows, axes[:, 1]] += zone[:, b] * y
                per_bounce[:, b] += reflect[patch_at(wall, fold(at)), b] / n
        per_bounce = np.log(per_bounce)
    out = np.zeros((count, len(BANDS)))
    np.add.at(out, path, per_bounce)
    return out


def images(index, directivity, check=False):
    """All image sources of the lattice that arrive within EARLY_S after the direct sound.
    check: like the ray tracing in the gate, no scattering and the material at the point itself."""
    src, axis = source_of(index)
    reach = RADIUS + C * EARLY_S
    rng = [np.arange(-int(reach / s) - 2, int(reach / s) + 3) for s in SIZE]
    k = np.stack(np.meshgrid(*rng, indexing="ij"), -1).reshape(-1, 3)
    pos = k * SIZE + np.where(k % 2 == 0, src, SIZE - src)
    v = pos - LISTENER
    r = np.linalg.norm(v, axis=1)
    keep = (r <= reach) & (abs(k).sum(1) > 0)
    k, v, r = k[keep], v[keep], r[keep]
    # Unfold each path: every lattice plane between listener and image is one bounce.
    path, wall, point, along = [], [], [], []
    for a in range(3):
        for q in range(-abs(k[:, a]).max(), abs(k[:, a]).max() + 2):
            with np.errstate(divide="ignore", invalid="ignore"):
                t = (q * SIZE[a] - LISTENER[a]) / v[:, a]
            on = np.where((t > 0) & (t < 1))[0]
            path.append(on)
            wall.append(np.full(len(on), 2 * a + q % 2))
            point.append(LISTENER + v[on] * t[on, None])
            along.append(t[on])
    path, wall, point, along = (np.concatenate(z) for z in (path, wall, point, along))
    assert (np.bincount(path, minlength=len(k)) == abs(k).sum(1)).all()
    zone = np.sqrt(C / BANDS * (along * (1 - along) * r[path])[:, None])      # First Fresnel radius.
    arrival = v / r[:, None]
    departure = -arrival * np.where(k % 2 == 0, 1, -1)
    out = dict(tau=(r - RADIUS) / C, distance=r, arrival=arrival, departure=departure, index=k)
    loss = wall_loss(len(k), path, wall, point, None if check else zone,
                     1 - ALPHA if check else (1 - ALPHA) * (1 - SCATTER))
    for label, freqs, table in (("octave", BANDS, directivity.octave), ("third", THIRDS, directivity.third)):
        matrix = interp_matrix(np.log2(BANDS), np.log2(freqs))
        air = matrix @ AIR_DB_PER_M
        energy = np.exp(loss @ matrix.T) * (RADIUS / r)[:, None] ** 2 * 10 ** (-air * (r - RADIUS)[:, None] / 10)
        out[label] = energy * directivity.lookup(table, axis, departure)
    return out


# --- Ray tracing -------------------------------------------------------------------------------

def sphere_rays(n, rng):
    """Evenly spread directions (Fibonacci lattice) with a random rotation."""
    z = 1 - (2 * np.arange(n) + 1) / n
    phi = np.arange(n) * np.pi * (3 - np.sqrt(5))
    s = np.sqrt(1 - z * z)
    u = np.stack([s * np.cos(phi), s * np.sin(phi), z], -1)
    q, r = np.linalg.qr(rng.standard_normal((3, 3)))
    return u @ (q * np.sign(np.diag(r))).T


# Bands traced together. A diffuser scatters 5 % at 125 Hz and 95 % at 1 kHz: with one probability for
# both, rays between facing diffusers gain energy at every bounce in some bands, right on average but
# with rare, audible outliers in the decay.
BAND_GROUPS = (slice(0, 3), slice(3, 4), slice(4, 9))


def trace(index, directivity, seed, alpha=None, scatter=None, air=AIR_DB_PER_M, rays=RAYS,
          keep_pure_early=False, max_s=TAIL_S):
    """trace_bands for all bands. Without scattering there is nothing to split."""
    alpha = ALPHA if alpha is None else alpha
    scatter = SCATTER if scatter is None else scatter
    groups = BAND_GROUPS if scatter.any() else (slice(None),)
    parts = [trace_bands(index, directivity, seed + 10 * i, alpha[:, g], scatter[:, g], air[g],
                         directivity.octave[..., g], rays, keep_pure_early, max_s)
             for i, g in enumerate(groups)]
    return tuple(np.concatenate(x, axis=-1) for x in zip(*parts))


def trace_bands(index, directivity, seed, alpha, scatter, air, table, rays, keep_pure_early, max_s):
    """Energy re. the direct sound at the receiver. Returns
    cell  (time bins, cells, bands): what the image sources do not cover,
    total (time bins, bands): every reflected path, for checks,
    pure  (2 windows, bands): specular-only paths 2.5-20 and 20-80 ms (gate)."""
    src, axis = source_of(index)
    nt, nc, nb = len(EDGES) - 1, len(CELLS), len(air)
    cell = np.zeros((nt * nc, nb))
    total = np.zeros((nt, nb))
    pure = np.zeros((2, nb))
    # Branch probability per patch, the same for these bands; the band weights keep it unbiased.
    prob = np.where(scatter.max(1) > 0, np.clip(scatter.mean(1), .05, .95), 0.0)
    prob = np.where(scatter.min(1) >= 1, 1.0, prob)       # Pure Lambert (checks only).
    with np.errstate(divide="ignore", invalid="ignore"):
        w_scat = np.where(prob[:, None] > 0, (1 - alpha) * scatter / prob[:, None], 0.0)
    with np.errstate(divide="ignore", invalid="ignore"):
        w_spec = np.where(prob[:, None] < 1, (1 - alpha) * (1 - scatter) / (1 - prob[:, None]), 0.0)
    receiver_volume = 4 / 3 * np.pi * RECEIVER_M ** 3
    norm = 4 * np.pi * RADIUS ** 2 / rays / receiver_volume
    reach = RADIUS + C * max_s
    for start in range(0, rays, RAY_CHUNK):
        n = min(RAY_CHUNK, rays - start)
        rng = np.random.default_rng([seed, index, start])
        d = sphere_rays(n, rng)
        p = np.tile(src, (n, 1))
        w = directivity.lookup(table, axis, d) * norm
        length = np.zeros(n)
        scattered = np.zeros(n, bool)
        bounces = 0
        while len(p):
            with np.errstate(divide="ignore", invalid="ignore"):
                t = np.where(d > 0, (SIZE - p) / d, np.where(d < 0, -p / d, np.inf))
            ax = np.argmin(t, 1)
            row = np.arange(len(p))
            seg = np.maximum(t[row, ax], 0)
            if bounces:                                   # The unreflected ray is the direct sound.
                oc = LISTENER - p
                tc = (oc * d).sum(1)
                miss2 = (oc * oc).sum(1) - tc * tc
                near = np.where(miss2 < RECEIVER_M ** 2)[0]
                half = np.sqrt(RECEIVER_M ** 2 - miss2[near])
                t0 = np.maximum(tc[near] - half, 0)
                t1 = np.minimum(tc[near] + half, seg[near])
                ok = (t1 > t0) & (length[near] + (t0 + t1) / 2 < reach)
                hit, t0, t1 = near[ok], t0[ok], t1[ok]
                if len(hit):
                    path = length[hit] + (t0 + t1) / 2
                    tau = (path - RADIUS) / C
                    e = w[hit] * (t1 - t0)[:, None] * 10 ** (-air * (path - RADIUS)[:, None] / 10)
                    slot = np.clip(np.searchsorted(EDGES, tau, "right") - 1, 0, nt - 1)
                    for b in range(nb):
                        total[:, b] += np.bincount(slot, e[:, b], nt)
                    keep = scattered[hit] | (tau > EARLY_S)
                    if keep.any():
                        where = np.argmax(-d[hit][keep] @ CELLS.T, 1)
                        flat = slot[keep] * nc + where
                        for b in range(nb):
                            cell[:, b] += np.bincount(flat, e[keep, b], nt * nc)
                    if keep_pure_early:
                        for i, (a, z) in enumerate(((.0025, .020), (.020, .080))):
                            m = ~scattered[hit] & (tau >= a) & (tau < z)
                            pure[i] += e[m].sum(0)
            # To the wall.
            p = np.clip(p + d * seg[:, None], 0, SIZE)
            length += seg
            far = d[row, ax] > 0
            wall = patch_at(2 * ax + far, p)
            is_scat = rng.random(len(p)) < prob[wall]
            w *= np.where(is_scat[:, None], w_scat[wall], w_spec[wall])
            d[row, ax] = -d[row, ax]
            s = np.where(is_scat)[0]
            if len(s):                                    # Lambert around the inward normal.
                r1, phi = rng.random(len(s)), rng.random(len(s)) * 2 * np.pi
                new = np.zeros((len(s), 3))
                a = ax[s]
                k = np.arange(len(s))
                new[k, a] = np.sqrt(r1) * np.where(far[s], -1, 1)
                new[k, (a + 1) % 3] = np.sqrt(1 - r1) * np.cos(phi)
                new[k, (a + 2) % 3] = np.sqrt(1 - r1) * np.sin(phi)
                d[s] = new
                scattered[s] = True
            bounces += 1
            alive = length < reach
            p, d, w, length, scattered = p[alive], d[alive], w[alive], length[alive], scattered[alive]
    return cell.reshape(nt, nc, nb), total, pure


# --- Checks of the energy model ----------------------------------------------------------------

def gate(directivity):
    print("GATE: scattering 0, ray tracing minus image sources (dB), receiver without a head")
    print("  window      speaker  " + " ".join(f"{int(f):>6}" for f in BANDS[OCT]))
    ok, table = True, {}
    zero = np.zeros_like(SCATTER)
    names = [s[0] for s in SPEAKERS]
    for name in GATE_SPEAKERS:
        i = names.index(name)
        im = images(i, directivity, check=True)
        pure = trace(i, directivity, RAY_SEED, scatter=zero, keep_pure_early=True, max_s=EARLY_S)[2]
        for w, (label, a, z) in enumerate((("2.5-20 ms", .0025, .020), ("20-80 ms", .020, .080))):
            want = im["octave"][(im["tau"] >= a) & (im["tau"] < z)].sum(0)
            diff = db(pure[w]) - db(want)
            table[f"{name} {label}"] = diff[OCT].round(3).tolist()
            print(f"  {label:<11} {name:<8} " + " ".join(f"{v:+6.2f}" for v in diff[OCT]))
            if label == "20-80 ms":
                ok &= bool(np.all(abs(diff[OCT]) <= 1.0))
    print("  gate (20-80 ms within 1 dB):", "PASS" if ok else "FAIL")
    return ok, table


def conservation(directivity):
    """No absorption, no air: the late energy rate must equal emitted energy * c / V."""
    zero = np.zeros_like(ALPHA)
    total = trace(2, directivity, RAY_SEED + 1, alpha=zero, air=np.zeros(len(BANDS)), rays=160_000,
                  max_s=.3)[1]
    u = sphere_rays(100_000, np.random.default_rng(1))
    mean_d = directivity.lookup(directivity.octave, source_of(2)[1], u).mean(0)
    mid = (EDGES[1:] + EDGES[:-1]) / 2
    m = (mid > .15) & (EDGES[1:] <= .3)
    rate = total[m].sum(0) / np.diff(EDGES)[m].sum()
    diff = db(rate) - db(4 * np.pi * RADIUS ** 2 * mean_d * C / SIZE.prod())
    print("Energy conservation, zero absorption, late rate re. theory (dB): "
          + " ".join(f"{v:+.2f}" for v in diff))
    return diff


def eyring():
    area = AREA.sum()
    mean = AREA @ ALPHA / area
    m = AIR_DB_PER_M / (10 / np.log(10))
    return 24 * np.log(10) / C * SIZE.prod() / (-area * np.log(1 - mean) + 4 * m * SIZE.prod())


def iso9613(f, celsius=20.0, humidity=50.0):
    t, t0 = celsius + 273.15, 293.15
    h = humidity * 10 ** (-6.8346 * (273.16 / t) ** 1.261 + 4.6151)
    fo = 24 + 4.04e4 * h * (.02 + h) / (.391 + h)
    fn = (t / t0) ** -.5 * (9 + 280 * h * np.exp(-4.17 * ((t / t0) ** (-1 / 3) - 1)))
    return 8.686 * f ** 2 * (1.84e-11 * (t / t0) ** .5 + (t / t0) ** -2.5 *
                             (.01275 * np.exp(-2239.1 / t) / (fo + f ** 2 / fo)
                              + .1068 * np.exp(-3352 / t) / (fn + f ** 2 / fn)))


def energy_t20(total):
    """T20 per band from the traced reflected energy."""
    out = []
    for b in range(total.shape[1]):
        e = np.cumsum(total[::-1, b])[::-1]
        d = db(e / e[0])
        m = (d <= -5) & (d >= -25)
        out.append(-60 / np.polyfit(EDGES[:-1][m], d[m], 1)[0])
    return np.array(out)


# --- Synthesis ---------------------------------------------------------------------------------

def interp_matrix(x_from, x_to):
    """Linear interpolation with held ends, as a matrix (len(x_to), len(x_from))."""
    return np.stack([np.interp(x_to, x_from, row) for row in np.eye(len(x_from))], 1)


def specular(head, im):
    """Sum of the image sources on the time axis of head.pair, (N_EARLY, 2)."""
    f = np.fft.rfftfreq(N_PATH, 1 / SR)
    matrix = interp_matrix(np.log2(THIRDS), np.log2(np.maximum(f, 1.0)))
    heads = {}
    out = np.zeros((N_EARLY // 2 + 1, 2), complex)
    grid = np.arange(-FRAC_HALF + 1, FRAC_HALF + 1)
    count = len(im["tau"])
    for a in range(0, count, 128):
        part = slice(a, min(a + 128, count))
        mag = np.sqrt(im["third"][part] @ matrix.T)
        cep = np.fft.irfft(np.log(np.maximum(mag, 1e-7)), N_PATH, axis=1)
        cep[:, 1:N_PATH // 2] *= 2
        cep[:, N_PATH // 2 + 1:] = 0
        ir = np.fft.irfft(np.exp(np.fft.rfft(cep, axis=1)), N_PATH, axis=1)[:, :N_PATH // 2]
        spec = np.fft.rfft(ir, N_EARLY, axis=1)
        # Fractional delay: windowed sinc, so nothing spreads further than FRAC_HALF samples.
        delay = im["tau"][part] * SR
        whole = np.floor(delay).astype(int)
        x = grid - (delay - whole)[:, None]
        taps = np.sinc(x) * (0.5 + 0.5 * np.cos(np.pi * np.clip(x / FRAC_HALF, -1, 1)))
        shifted = np.zeros((len(delay), N_EARLY))
        shifted[np.arange(len(delay))[:, None], (whole[:, None] + grid) % N_EARLY] = taps
        spec *= np.fft.rfft(shifted, axis=1)
        for j, i in enumerate(range(part.start, part.stop)):
            h = head.pair(im["arrival"][i])
            key = id(h)
            if key not in heads:
                heads[key] = np.fft.rfft(h, N_EARLY, axis=0)
            out += heads[key] * spec[j][:, None]
    return np.fft.irfft(out, N_EARLY, axis=0)


def band_weights(n):
    """Power-complementary octave weights (squares sum to one); the end bands cover the rest."""
    lf = np.log2(np.maximum(np.fft.rfftfreq(n, 1 / SR), 1.0) / BANDS[0])
    w = np.clip(1 - abs(lf[None] - np.arange(len(BANDS))[:, None]), 0, 1)
    w[0] = np.where(lf < 0, 1, w[0])
    w[-1] = np.where(lf > len(BANDS) - 1, 1, w[-1])
    return np.sin(np.pi / 2 * w)


def diffuse(head, index, cell):
    """Independent noise per arrival cell and octave, shaped by the traced energies, via the head."""
    weights = band_weights(N_SYN)
    length = int(TAIL_S * SR)
    edges = np.round(EDGES * SR).astype(int)
    width = np.diff(edges)
    out = np.zeros((N_SYN // 2 + 1, 2), complex)
    for c in range(len(CELLS)):
        energy = cell[:, c]
        if not energy.any():
            continue
        rng = np.random.default_rng([NOISE_SEED, index, c])
        noise = np.fft.rfft(rng.standard_normal((len(BANDS), N_SYN)), axis=1)
        noise = np.fft.irfft(noise * weights, N_SYN, axis=1)[:, :length]
        envelope = np.repeat(np.sqrt(energy / width[:, None]), width, axis=0).T     # (bands, samples)
        mono = (noise * envelope).sum(0)
        out += np.fft.rfft(head.pair(CELLS[c]), N_SYN, axis=0) * np.fft.rfft(mono, N_SYN)[:, None]
    return np.fft.irfft(out, N_SYN, axis=0)[:N_EARLY * 2]


def place(x, peak):
    """head.pair time axis to output time axis: the front direct-sound peak lands on DIRECT."""
    out = np.zeros((FRAMES, 2))
    at, skip = max(0, DIRECT - peak), max(0, peak - DIRECT)
    n = min(len(x) - skip, FRAMES - at)
    out[at:at + n] = x[skip:skip + n]
    return out


def filtered(x, response):
    """x (..., frames, ears) through a half spectrum of length N_FFT."""
    return np.fft.irfft(np.fft.rfft(x, N_FFT, axis=-2) * response[:, None], N_FFT, axis=-2)[..., :FRAMES, :]


def highpass():
    f = np.fft.rfftfreq(N_FFT, 1 / SR)
    r = (np.maximum(f, 1.0) / HIGHPASS_HZ) ** 4
    return vr.min_phase(r / np.sqrt(1 + r ** 2), N_FFT)


def calibration(total):
    """One filter for all channels, from the power average of all speakers and both ears."""
    f = np.fft.rfftfreq(N_FFT, 1 / SR)
    grid = 1000.0 * 2.0 ** (np.arange(-72, 53) / 12.0)
    power = (abs(np.fft.rfft(total, N_FFT, axis=1)) ** 2).mean((0, 2))
    level = np.array([power[(f >= c / 2 ** (1 / 6)) & (f < c * 2 ** (1 / 6))].mean() for c in grid])
    ref = level[(grid >= 500) & (grid <= 2000)].mean()
    curve = np.clip(-db(level / ref), -6.0, 6.0)
    at40 = np.interp(np.log2(40.0), np.log2(grid), curve)
    curve = np.where(grid < 40, at40, curve)
    curve *= np.clip(np.log2(400.0 / grid) / np.log2(400.0 / 250.0), 0, 1)
    curve *= np.clip(np.log2(grid / 18.0) / np.log2(40.0 / 18.0), 0, 1)
    full = np.interp(np.log2(np.maximum(f, 1.0)), np.log2(grid), curve)
    full[(f >= 400) | (f <= 18)] = 0
    return vr.min_phase(10 ** (full / 20), N_FFT), grid, curve


# --- Build -------------------------------------------------------------------------------------

def start_worker(key):
    global WORKER
    use_room(key)
    WORKER = Directivity()


def energies(index):
    """Image sources and ray tracing of one speaker; seeds depend on the speaker only."""
    return images(index, WORKER), trace(index, WORKER, RAY_SEED)[:2]


def assemble():
    start = time.time()
    head, directivity = vr.Head(), Directivity()
    iso = iso9613(BANDS)
    print("Air dB/m given: " + " ".join(f"{v:.4f}" for v in AIR_DB_PER_M))
    print("ISO 9613-1    : " + " ".join(f"{v:.4f}" for v in iso))
    print("Directivity index, octaves (dB): " + " ".join(
        f"{v:.1f}" for v in -db(directivity.lookup(
            directivity.octave, np.array([0.0, 1, 0]), sphere_rays(100_000, np.random.default_rng(2))).mean(0))))
    pool = ProcessPoolExecutor(WORKERS, get_context("spawn"), start_worker, (ROOM,))
    jobs = [pool.submit(energies, i) for i in range(len(SPEAKERS))]
    ok, gate_table = gate(directivity)
    lossless = conservation(directivity)
    if not ok:
        pool.shutdown(cancel_futures=True)
        raise SystemExit("Gate failed: no synthesis.")

    peak = int(np.argmax(abs(head.pair(vr.direction(30.0, 0.0))[:, 0])))
    n = len(SPEAKERS)
    direct, spec, diff = (np.zeros((n, FRAMES, 2)) for _ in range(3))
    windows = np.zeros((n, 3, len(BANDS)))
    cell_all = np.zeros((n, len(EDGES) - 1, len(CELLS), len(BANDS)))
    total_all = np.zeros((n, len(EDGES) - 1, len(BANDS)))
    hp = highpass()
    counts = []
    for i, (name, az, el) in enumerate(SPEAKERS):
        direct[i] = place(head.pair(vr.direction(float(az), float(el))), peak)
        im, (cell, total) = jobs[i].result()
        counts.append(len(im["tau"]))
        cell_all[i], total_all[i] = cell, total
        spec[i] = filtered(place(specular(head, im), peak), hp)
        diff[i] = filtered(place(diffuse(head, i, cell), peak), hp)
        scat = cell.sum(1)
        for w, (a, z) in enumerate(((.0025, .020), (.020, .080), (.080, TAIL_S))):
            bins = (EDGES[:-1] >= a - .0006) & (EDGES[:-1] < z - 1e-9)
            if w == 0:
                bins = EDGES[:-1] < z - 1e-9           # Include anything before 2.5 ms.
            im_m = (im["tau"] < z) if w == 0 else (im["tau"] >= a) & (im["tau"] < z)
            windows[i, w] = scat[bins].sum(0) + (im["octave"][im_m].sum(0) if w < 2 else 0)
        print(f"  synthesized {name}: {counts[-1]} image sources ({time.time() - start:.0f} s)")

    pool.shutdown()
    total = direct + spec + diff
    response, grid, curve = calibration(total)
    mixed = filtered(total, response)                        # (speakers, frames, ears)
    unfaded = np.concatenate(list(mixed), axis=1)
    out = vr.fade_out(unfaded.copy())
    gain = vr.front_gain(out.astype(np.float32))
    y = vr.finish(out, gain)
    return dict(y=y, gain=gain, peak=peak, direct=direct, specular=spec, diffuse=diff,
                response=response, grid=grid, curve=curve, windows=windows, cell=cell_all,
                traced=total_all, unfaded=unfaded, gate=gate_table, lossless=lossless, iso=iso,
                counts=counts, head=head, directivity=directivity)


def room_json(p):
    head = p["head"]
    return dict(
        name=NAME, script="build-ideal-room.py", script_version=VERSION,
        coordinates="x left, y front, z up; azimuth counterclockwise from front; degrees; metres",
        sample_rate=SR, frames=FRAMES, direct_sample=DIRECT, speed_of_sound=C,
        size_xyz=SIZE.tolist(), listener_xyz=LISTENER.tolist(), speaker_radius=RADIUS,
        speakers=[dict(name=n, azimuth=a, elevation=e, position=source_of(i)[0].round(4).tolist())
                  for i, (n, a, e) in enumerate(SPEAKERS)],
        bands_hz=BANDS.tolist(),
        materials_absorption={k: v.tolist() for k, v in ABSORPTION.items()},
        layout={k: dict(patches=v[0], rest=v[1]) for k, v in LAYOUT.items()},
        scattering_qrd=SCATTER_QRD.tolist(), scattering_other=SCATTER_FLAT.tolist(),
        patches=[dict(name=n, area_m2=round(float(a), 3), absorption=x.round(5).tolist(), scattering=y.round(5).tolist())
                 for n, a, x, y in zip(PATCHES, AREA, ALPHA, SCATTER)],
        air_db_per_m=AIR_DB_PER_M.tolist(), air_applied_over=f"path length minus the {RADIUS:g} m of the direct sound",
        image_materials="averaged over the first Fresnel zone of each bounce, per octave", image_limit_s=EARLY_S, image_counts=p["counts"],
        rays=dict(per_speaker=RAYS, receiver_radius_m=RECEIVER_M, max_s=TAIL_S, seed=RAY_SEED,
                  time_edges_s=EDGES.round(4).tolist(), direction_cells=len(CELLS), noise_seed=NOISE_SEED,
                  branch_probability="per patch, clip(mean scattering, .05, .95)",
                  bands_traced_together=[[63, 125, 250], [500], [1000, 2000, 4000, 8000, 16000]]),
        highpass=dict(hz=HIGHPASS_HZ, order=4, on="specular and diffuse"),
        calibration=dict(full_to_hz=250, zero_from_hz=400, limit_db=6, hold_below_hz=40, zero_at_hz=18,
                         grid_hz=p["grid"].round(2).tolist(), curve_db=p["curve"].round(3).tolist()),
        fade_out_samples=vr.FADE, final_gain=p["gain"],
        synthesis="(direct + specular + diffuse) per speaker through the calibration filter "
                  "(rfft 65536), keep frames, fade, * final_gain, float32",
        hrtf=dict(dataset="SADIE II, subject D1 (Neumann KU100), HRIR WAV 48 kHz 24 bit",
                  record="https://zenodo.org/records/12092466", license="Apache License 2.0",
                  files=len(head.files), sha256_of_sorted_names_and_bytes=head.digest),
        directivity=dict(dataset="Sound-source directivity dataset for four loudspeakers, Aalto Acoustics Lab",
                         record="https://zenodo.org/records/10255555", license="CC BY 4.0",
                         speaker="Genelec 8030B", used="every 5 deg azimuth, mirror average, power re. axis",
                         sha256_of_used_files=p["directivity"].digest),
    )


NOTICE = """These impulse responses and room data are derived from:

1. The SADIE II database (University of York, https://www.york.ac.uk/sadie-project/database.html,
   https://zenodo.org/records/12092466), subject D1, Neumann KU100 HRIRs, licensed under the
   Apache License, Version 2.0 (http://www.apache.org/licenses/LICENSE-2.0).

2. "Sound-source directivity dataset for four loudspeakers", Aalto Acoustics Lab,
   https://zenodo.org/records/10255555, licensed CC BY 4.0
   (https://creativecommons.org/licenses/by/4.0/). Related paper: Gallien, Prawda and Schlecht,
   AES ASR 2024.

Both have been modified: left/right symmetrization of the head responses and of the loudspeaker
directivity, band averaging of the directivity, simulation of a virtual room (reflections and
reverberation), low-frequency equalization and level normalization.
"""


def wav_bytes(y):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "a.wav"
        vr.prod.write_wav_f32(path, SR, y)
        return path.read_bytes()


# --- Report and self-check ---------------------------------------------------------------------

def report(p):
    oct_head = " ".join(f"{int(f):>6}" for f in BANDS)
    print("\nReflected energy re. direct (dB), energy model before high-pass and calibration")
    print(f"  {'window':<10} {'group':<13}{oct_head}")
    for w, label in enumerate(("2.5-20 ms", "20-80 ms", ">80 ms")):
        for group, ids in GROUPS.items():
            v = db(p["windows"][ids, w].mean(0))
            print(f"  {label:<10} {group:<13}" + " ".join(f"{a:+6.1f}" for a in v))
    print("\nDecay (s)        " + oct_head)
    print("  Eyring        " + " ".join(f"{v:6.3f}" for v in eyring()))
    print("  T20, rays     " + " ".join(f"{v:6.3f}" for v in energy_t20(p["traced"].sum(0))))
    reflected = (p["specular"] + p["diffuse"]).transpose(1, 0, 2).reshape(FRAMES, -1)
    full = p["y"].astype(float)
    for label, x in (("T20, refl. IR", reflected), ("T20, final  ", full)):
        print(f"  {label} " + " ".join(f"{vr.decay_t20(vr.band(x, f)):6.3f}" for f in BANDS))
    print("\nCalibration curve (dB): " + " ".join(
        f"{f:g}:{np.interp(np.log2(f), np.log2(p['grid']), p['curve']):+.2f}"
        for f in (20, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400)))


def check(p, y):
    """Checks of the final file y; p is a fresh assembly of the same parts."""
    x = y.astype(float)
    n = len(SPEAKERS)
    print("\nSelf-check")
    print(f"  finite: {bool(np.isfinite(x).all())}, shape {y.shape}, peak {abs(x).max():.4f}")
    # Direct sound: file minus everything else must be head.pair, shifted, filtered, scaled.
    rest = filtered(p["specular"] + p["diffuse"], p["response"])
    rest = vr.fade_out(np.concatenate(list(rest), axis=1))
    want = np.zeros_like(x)
    cal = np.fft.irfft(p["response"], N_FFT)
    for i, (_, az, el) in enumerate(SPEAKERS):
        h = p["head"].pair(vr.direction(float(az), float(el)))
        for ear in (0, 1):
            want[:, 2 * i + ear] = place(np.stack([np.convolve(h[:, ear], cal)] * 2, -1), p["peak"])[:, 0]
    want = vr.fade_out(want)
    err = x / p["gain"] - rest - want
    print(f"  direct part vs head.pair (delay, gain, LF calibration): error {db((err ** 2).sum() / (want ** 2).sum()):.0f} dB")
    top = abs(x).max()
    early = (p["specular"] + p["diffuse"])[:, :DIRECT]
    early_cal = rest[:DIRECT] * p["gain"]
    print(f"  reflected part before sample {DIRECT}: max {20 * np.log10(abs(early_cal).max() / top + 1e-30):.0f} dB re. peak"
          f" (before calibration {20 * np.log10(abs(early).max() * p['gain'] / top + 1e-30):.0f} dB)")
    print(f"  whole file before sample {DIRECT - 40} (HRIR lead-in): max {20 * np.log10(abs(x[:DIRECT - 40]).max() / top + 1e-30):.0f} dB re. peak")
    u = p["unfaded"]
    block = int(.01 * SR)
    energy = (u ** 2).sum(1)
    blocks = energy[:len(energy) // block * block].reshape(-1, block).sum(1)
    print(f"  end of file, last 10 ms before fade re. strongest 10 ms: {db(blocks[-1] / blocks.max()):.0f} dB;"
          f" re. total: {db(blocks[-1] / energy.sum()):.0f} dB")
    level = db((x ** 2).sum(0))
    print(f"  broadband level L->L minus R->R: {level[0] - level[3]:+.3f} dB; C->L minus C->R: {level[4] - level[5]:+.3f} dB;"
          f" L->R minus R->L: {level[1] - level[2]:+.3f} dB  (limit 0.30)")
    for label, pair in (("C", x[:, 4:6]), ("L+R", x[:, 0:2] + x[:, 2:4])):
        v = [db((vr.band(pair, f)[:, 0] ** 2).sum() / (vr.band(pair, f)[:, 1] ** 2).sum()) for f in (250, 500, 1000, 2000, 4000)]
        print(f"  ear difference {label:<4} 250 500 1k 2k 4k (dB): " + " ".join(f"{a:+.2f}" for a in v))
    assert x.shape == (FRAMES, 2 * n)


def outputs(out):
    return [out / "NOTICE.txt", out / f"{NAME}.wav"] + [
        out / NAME / f for f in ("room.json", "parts.npz", "calibration.npz", "energies.npz")]


def main():
    parser = argparse.ArgumentParser(description="Build or verify an Ideal virtual room.")
    parser.add_argument("--room", choices=ROOMS, default="standard")
    parser.add_argument("--out", type=Path, help="default: build/candidates/<room folder>")
    parser.add_argument("--overwrite", action="store_true", help="replace existing outputs")
    parser.add_argument("--verify", action="store_true", help="rebuild in memory and check; writes nothing")
    args = parser.parse_args()
    use_room(args.room)
    out = (args.out or ROOT / "build/candidates" / ROOMS[args.room]["out"]).resolve()
    live = vr.SUPPORT.resolve()
    if str(out).lower() == str(live).lower() or str(out).lower().startswith(str(live).lower() + os.sep):
        raise SystemExit("Refusing to write into the live AudioStage data directory.")
    existing = [p for p in outputs(out) if p.exists()]
    if args.verify:
        if len(existing) != len(outputs(out)):
            raise SystemExit("Nothing to verify: outputs are missing.")
    elif existing and not args.overwrite:
        raise SystemExit(f"Refusing to overwrite {existing[0]} (use --overwrite)")

    start = time.time()
    p = assemble()
    report(p)
    wav = out / f"{NAME}.wav"
    if args.verify:
        same = wav.read_bytes() == wav_bytes(p["y"])
        print(f"\nRebuild is byte-identical to the file on disk: {same}")
        check(p, vr.prod.read_wav_f32(wav)[1])
        if not same:
            raise SystemExit(1)
    else:
        folder = out / NAME
        folder.mkdir(parents=True, exist_ok=True)
        wav.unlink(missing_ok=True)                  # The WAV writer only creates new files.
        vr.prod.write_wav_f32(wav, SR, p["y"])
        (folder / "room.json").write_text(json.dumps(room_json(p), indent=2) + "\n")
        np.savez(folder / "parts.npz", direct=p["direct"], specular=p["specular"], diffuse=p["diffuse"])
        np.savez(folder / "calibration.npz", filter=np.fft.irfft(p["response"], N_FFT),
                 final_gain=np.float64(p["gain"]), grid_hz=p["grid"], curve_db=p["curve"])
        np.savez_compressed(folder / "energies.npz", scattered_and_late=p["cell"].astype(np.float32),
                            traced_total=p["traced"], windows=p["windows"], cell_directions=CELLS,
                            time_edges_s=EDGES, bands_hz=BANDS)
        (out / "NOTICE.txt").write_text(NOTICE)
        check(p, vr.prod.read_wav_f32(wav)[1])
    print(f"\nSHA-256 {hashlib.sha256(wav.read_bytes()).hexdigest()}  {wav}")
    print(f"total {time.time() - start:.0f} s")


if __name__ == "__main__":
    main()
