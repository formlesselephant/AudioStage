#!/usr/bin/env python3
"""Builds two virtual control rooms (22ch 7.1.4) for a listening trial.

Direct sound and image-source reflections use the SADIE-II KU100 HRIRs. Every speaker pair is an
exact left/right mirror, and the centre is identical at both ears up to the diffuse tail. Phase is
the measured one (no minimum-phase conversion). The late tail is noise with diffuse-field ear
correlation; mirrored speakers swap the ears of the same tail.
Angles: L/R 30, sides 90, rears 135, heights 45/45 (Dolby allows 30-55 elevation).
Decay and early reflections aim at ITU-R BS.1116: 0.2-0.4 s; reflections under 15 ms at least 10 dB
below the direct sound. Sources are only read; existing outputs are never overwritten.
"""
import importlib.util
import struct
import sys
from pathlib import Path

import numpy as np

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
RAW = Path.home() / "Library/Application Support/AudioStage/Raw/SADIE-II/D1_KU100/D1/D1_HRIR_WAV/48K_24bit"
SR, C = 48000, 343.0
FRAMES = int(0.5 * SR)
DIRECT = 96                      # Arrival of the direct sound in the output file.
SPEAKERS = [(30, 0), (330, 0), (0, 0), (90, 0), (270, 0), (135, 0), (225, 0),
            (45, 45), (315, 45), (135, 45), (225, 45)]
MIRROR = [1, 0, 2, 4, 3, 6, 5, 8, 7, 10, 9]
BANDS = [125, 250, 500, 1000, 2000, 4000, 8000]
# Listener at the centre line. Metres: width, depth, height; ear position; speaker radius.
ROOM, EAR, RADIUS = (6.0, 7.0, 3.2), (3.0, 3.2, 1.2), 2.0
VARIANTS = {   # decay per band (s), first-reflection wall gain per band, tail level re direct (dB)
    "Ideal A": dict(rt=[.30, .25, .22, .21, .20, .19, .16], wall=[.55, .45, .36, .32, .29, .27, .24], tail=-13.0),
    "Ideal B": dict(rt=[.42, .37, .34, .33, .31, .28, .22], wall=[.62, .52, .43, .38, .35, .32, .28], tail=-9.0),
}


def load_prod():
    spec = importlib.util.spec_from_file_location("prod", ROOT / "Scripts/build-production-brirs.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read_pcm24(path):
    data, pos = path.read_bytes(), 12
    while pos < len(data):
        cid, size = data[pos:pos + 4], struct.unpack("<I", data[pos + 4:pos + 8])[0]
        if cid == b"fmt ":
            _, nch, sr = struct.unpack("<HHI", data[pos + 8:pos + 16])
            bits = struct.unpack("<H", data[pos + 22:pos + 24])[0]
        elif cid == b"data":
            b = np.frombuffer(data[pos + 8:pos + 8 + size], np.uint8).reshape(-1, nch, 3).astype(np.int32)
            assert sr == SR and bits == 24 and nch == 2, path
            v = b[..., 0] | b[..., 1] << 8 | b[..., 2] << 16
            return ((v ^ 0x800000) - 0x800000) / 8388608.0
        pos += 8 + size + (size & 1)
    raise ValueError(path)


class Head:
    """Nearest measured direction, averaged with its mirror image so left and right match exactly."""

    def __init__(self):
        self.files, dirs = [], []
        for p in RAW.glob("azi_*_ele_*.wav"):
            _, a, _, e = p.stem.split("_")
            self.files.append(p)
            dirs.append((float(a.replace(",", ".")), float(e.replace(",", "."))))
        self.dirs = np.array(dirs)
        self.unit = self.vector(self.dirs[:, 0], self.dirs[:, 1])
        self.cache = {}

    @staticmethod
    def vector(az, el):
        az, el = np.radians(az), np.radians(el)
        return np.stack([np.cos(el) * np.sin(az), np.cos(el) * np.cos(az), np.sin(el)], -1)  # +x is left

    def raw(self, u):
        i = int(np.argmax(self.unit @ u))
        if i not in self.cache:
            self.cache[i] = read_pcm24(self.files[i])
        return self.cache[i]

    def pair(self, u):
        """Averages magnitude and arrival separately, so mirroring does not comb-filter the treble."""
        a, b = self.raw(u), self.raw(u * np.array([-1.0, 1.0, 1.0]))[:, ::-1]
        out = np.zeros((512, 2))
        for ear in (0, 1):
            x, y = np.fft.rfft(a[:, ear], 512), np.fft.rfft(b[:, ear], 512)
            f = np.arange(257)
            cc = np.fft.irfft(np.fft.rfft(a[:, ear], 8192) * np.conj(np.fft.rfft(b[:, ear], 8192)), 65536)
            lag = np.argmax(np.concatenate([cc[-320:], cc[:321]])) - 320
            lag /= 8.0                                          # a arrives this many samples after b
            x *= np.exp(1j * np.pi * f * lag / 512)            # Move both to the mean arrival.
            y *= np.exp(-1j * np.pi * f * lag / 512)
            mag = np.sqrt(0.5 * (abs(x) ** 2 + abs(y) ** 2))
            s = x + y
            out[:, ear] = np.fft.irfft(mag * s / np.maximum(abs(s), 1e-9), 512)
        return out


def band_curve(values, freqs):
    return np.interp(np.log2(np.maximum(freqs, 20)), np.log2(BANDS), values)


def min_phase(mag, n):
    full = np.fft.irfft(np.log(np.maximum(mag, 1e-6)), n)
    w = np.zeros(n)
    w[0] = w[n // 2] = 1
    w[1:n // 2] = 2
    return np.exp(np.fft.rfft(full * w, n))


def early(head, az, el, spec):
    n = 16384
    freqs = np.fft.rfftfreq(n, 1 / SR)
    wall = min_phase(band_curve(spec["wall"], freqs), n)
    d = Head.vector(az, el) * RADIUS
    # Speakers stay inside the room for every angle used here.
    src = np.array([EAR[0] + d[0], EAR[1] + d[1], EAR[2] + d[2]])
    out = np.zeros((n // 2 + 1, 2), complex)
    for order in ((x, y, z) for x in range(-2, 3) for y in range(-2, 3) for z in range(-2, 3)):
        bounces = sum(map(abs, order))
        if bounces > 2:
            continue
        img = np.array([(k * L + (s if k % 2 == 0 else L - s)) for k, L, s in zip(order, ROOM, src)])
        v = img - np.array(EAR)
        dist = np.linalg.norm(v)
        delay = (dist - RADIUS) / C * SR
        if delay > 0.040 * SR:
            continue
        h = np.fft.rfft(head.pair(v / dist), n, axis=0)
        shift = np.exp(-2j * np.pi * freqs / SR * delay)
        out += h * (shift * wall ** bounces * RADIUS / dist)[:, None]
    return np.fft.irfft(out, n, axis=0)


def tail(spec, seed):
    """Diffuse decay: per-band noise, low-frequency ear correlation of a diffuse field, soft onset."""
    rng = np.random.default_rng(seed)
    n = 65536
    f = np.fft.rfftfreq(n, 1 / SR)
    coh = np.sinc(2 * f * 0.17 / C) * np.exp(-(f / 1500.0) ** 2)  # np.sinc includes pi
    p, q = (np.fft.rfft(rng.standard_normal(n)) for _ in range(2))
    a, b = np.sqrt((1 + coh) / 2), np.sqrt((1 - coh) / 2)
    ears = [a * p + b * q, a * p - b * q]
    t = np.arange(FRAMES) / SR
    out = np.zeros((FRAMES, 2))
    edges = [0.0] + [np.sqrt(x * y) for x, y in zip(BANDS, BANDS[1:])] + [SR / 2]
    lf = np.log2(np.maximum(f, 1.0))
    masks = []
    for i in range(len(BANDS)):
        lo, hi = np.log2(max(edges[i], 1e-3)), np.log2(edges[i + 1])
        up = np.ones_like(f) if i == 0 else np.clip((lf - lo) / 0.5 + 0.5, 0, 1)
        dn = np.ones_like(f) if i == len(BANDS) - 1 else np.clip((hi - lf) / 0.5 + 0.5, 0, 1)
        masks.append(np.sin(np.pi / 2 * up) * np.sin(np.pi / 2 * dn))
    # Pink-neutral band energy (white spectrum), gently rolled off above 6 kHz and below 40 Hz.
    shape = 1 / np.sqrt(1 + (f / 9000.0) ** 2) * (1 - np.exp(-(f / 45.0) ** 2))
    for m, rt in zip(masks, spec["rt"]):
        env = 10 ** (-3 * t / rt) / np.sqrt(rt)
        for e in (0, 1):
            out[:, e] += np.fft.irfft(ears[e] * m * shape, n)[:FRAMES] * env
    return out


def onset(start_ms, full_ms):
    t = np.arange(FRAMES) / SR * 1000 - DIRECT / SR * 1000
    r = np.clip((t - start_ms) / (full_ms - start_ms), 0, 1)
    return np.sin(np.pi / 2 * r) ** 2


def energy(x):
    f = np.fft.rfftfreq(65536, 1 / SR)
    m = (f >= 150) & (f <= 6000)
    p = sum(abs(np.fft.rfft(x[:, e], 65536)) ** 2 for e in range(x.shape[1]))
    return np.sum(p[m] / f[m]) / np.sum(1 / f[m])


def build(head, spec):
    x = np.zeros((FRAMES, 22))
    fade = np.ones(FRAMES)
    k = int(.03 * SR)
    fade[-k:] = np.cos(np.linspace(0, np.pi / 2, k)) ** 2
    peak = int(np.argmax(abs(head.pair(Head.vector(30.0, 0.0))[:, 0])))
    for i, (az, el) in enumerate(SPEAKERS):
        j = MIRROR[i]
        if j < i:
            x[:, 2 * i], x[:, 2 * i + 1] = x[:, 2 * j + 1], x[:, 2 * j]
            continue
        dry = np.zeros((FRAMES, 2))
        e = early(head, float(az), float(el), spec)
        cut = e[:FRAMES - (DIRECT - peak)] if DIRECT >= peak else e[peak - DIRECT:]
        at = max(0, DIRECT - peak)
        m = min(len(cut), FRAMES - at)
        dry[at:at + m] = cut[:m]
        d = head.pair(Head.vector(float(az), float(el)))
        late = tail(spec, 3100 + i) * onset(6.0, 32.0)[:, None]
        if i == 2:                       # Same energy at both ears for the centre.
            late /= np.sqrt([energy(late[:, :1]), energy(late[:, 1:])])[None, :]
        late *= np.sqrt(energy(d) / energy(late)) * 10 ** (spec["tail"] / 20)
        x[:, 2 * i:2 * i + 2] = (dry + late) * fade[:, None]
    return x


def calibrate(x):
    """Speaker calibration: flat below 300 Hz per mirrored pair, plus one gentle shared treble trim.

    Both ears of a speaker, and both speakers of a pair, get the same minimum-phase filter, so
    symmetry and interaural cues are untouched.
    """
    n = 65536
    f = np.fft.rfftfreq(n, 1 / SR)
    grid = 1000.0 * 2.0 ** (np.arange(-72, 53) / 12.0)            # 15.6 Hz to 19 kHz, 1/12 octave
    spec = np.fft.rfft(x, n, axis=0)

    def smooth(p):
        return np.array([p[(f >= c / 2 ** (1 / 6)) & (f < c * 2 ** (1 / 6))].mean() for c in grid])

    level = np.array([smooth((abs(spec[:, 2 * i:2 * i + 2]) ** 2).sum(1)) for i in range(11)])
    ref = level[:, (grid >= 500) & (grid <= 2000)].mean(1, keepdims=True)
    rel = 10 * np.log10(level / ref)
    high = np.clip(-10 * np.log10((level / ref).mean(0)), -2.0, 2.0)
    high *= np.clip(np.log2(grid / 1500.0), 0, 1) * np.clip(np.log2(19000.0 / grid) / 0.4, 0, 1)
    low_weight = np.clip(np.log2(600.0 / grid), 0, 1) * np.clip(np.log2(grid / 20.0) / 0.6, 0, 1)
    for i in range(11):
        low = np.clip(-0.5 * (rel[i] + rel[MIRROR[i]]), -6.0, 9.0) * low_weight
        db = np.interp(np.log2(np.maximum(f, 1.0)), np.log2(grid), low + high)
        spec[:, 2 * i:2 * i + 2] *= min_phase(10 ** (db / 20), n)[:, None]
    y = np.fft.irfft(spec, n, axis=0)[:FRAMES]
    k = int(.03 * SR)
    y[-k:] *= np.cos(np.linspace(0, np.pi / 2, k))[:, None] ** 2
    return y


def main():
    out = Path(sys.argv[1])
    prod, head = load_prod(), Head()
    for name, spec in VARIANTS.items():
        y = prod.normalize_front_autolevel(calibrate(prod.clean_pre_peak(build(head, spec), SR, .5, .25)).astype(np.float32), SR)
        path = out / f"Studio - {name}.wav"
        prod.write_wav_f32(path, SR, y)
        print(path.name, {k: round(float(v), 3) for k, v in prod.measure_metrics(path).items()})


if __name__ == "__main__":
    main()
