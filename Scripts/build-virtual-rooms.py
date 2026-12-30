#!/usr/bin/env python3
"""Builds the two approved virtual rooms (22ch 7.1.4 BRIR) from the SADIE-II KU100 HRIRs.

Each speaker is rendered on its own: direct sound plus third-order image sources (directional
loudspeaker), then a diffuse noise tail that only supplies the energy still missing from the
target decay, then per-speaker calibration and one common loudness gain. All random seeds are
fixed, so repeated runs give identical bytes.

Besides the WAVs, a data directory per room keeps the unsummed parts for later re-rendering
(head tracking, another HRTF project). --verify checks an existing output directory.

Coordinates: x to the left, y to the front, z up. Azimuth is counterclockwise from the front.
"""
import argparse
import hashlib
import importlib.util
import json
import os
import struct
import sys
from pathlib import Path

os.environ.setdefault("VECLIB_MAXIMUM_THREADS", "1")   # Stay out of the way of audio playback.
os.environ.setdefault("OMP_NUM_THREADS", "1")
import numpy as np

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
SUPPORT = Path.home() / "Library/Application Support/AudioStage"
RAW = SUPPORT / "Raw/SADIE-II/D1_KU100/D1/D1_HRIR_WAV/48K_24bit"
VERSION = "1.0"

# --- Data tables -------------------------------------------------------------------------------

# name, azimuth, elevation (degrees), tail noise seed. Add speakers at the end with new seeds.
# Every speaker changes the shared treble trim, so more speakers shift existing ones slightly.
# The first three rows must stay L, R, C (loudness reference and checks).
SPEAKERS = [
    ("L", 30, 0, 3100), ("R", 330, 0, 3101), ("C", 0, 0, 3102),
    ("Ls", 90, 0, 3103), ("Rs", 270, 0, 3104), ("Lrs", 135, 0, 3105), ("Rrs", 225, 0, 3106),
    ("Ltf", 45, 45, 3107), ("Rtf", 315, 45, 3108), ("Ltr", 135, 45, 3109), ("Rtr", 225, 45, 3110),
]
BANDS = [125, 250, 500, 1000, 2000, 4000, 8000]        # Hz, octave centres for the tables below.
# The set holds 400 takes at the zenith; the approved rooms used this one for the diffuse field.
ZENITH_AZIMUTH = 33.0

GEOMETRY = dict(
    size=(6.0, 7.0, 3.2),                  # width (x), depth (y), height (z), metres
    listener=(3.0, 7.0 * 3.2 / 7.0, 1.2),  # on the centre line
    speaker_radius=2.0,
)
# 10*log10(2p+1) is the directivity index: about 2, 4, 6, 6, 7, 8, 9 dB.
DIRECTIVITY_POWER = [.3, .8, 1.5, 1.6, 2.0, 2.5, 3.5]

# Wall reflection (pressure gain per bounce) and decay time are independent choices.
# reflected_db is the target reflected/direct energy before subtracting the image sources.
ROOMS = {
    "Studio - Ideal": dict(
        wall_gain=[.55, .45, .36, .32, .29, .27, .24],
        decay_s=[.30, .25, .22, .21, .20, .19, .16],
        reflected_db=-7.6),
    "Cinema - Ideal": dict(
        wall_gain=[.62, .52, .43, .38, .35, .32, .28],
        decay_s=[.42, .37, .34, .33, .31, .28, .22],
        reflected_db=-5.8),
}
# Since 2026-12-30 the released Studio - Ideal comes from build-ideal-room.py; this one is the 3.11 version.
APPROVED = {"Studio - Ideal": "Trial - Ideal A center.wav", "Cinema - Ideal": "Trial - Ideal B center.wav"}

SR, C = 48000, 343.0
FRAMES = int(0.5 * SR)
DIRECT = 96                 # Arrival of the direct sound in the output file (samples).
DIRECT_WINDOW = (56, 196)   # Samples treated as direct sound when fitting the tail.
ORDER = 3
LIMIT_S = .055              # Latest image source.
N_EARLY = 16384
N_FFT = 65536
FADE = int(.03 * SR)


def load_prod():
    spec = importlib.util.spec_from_file_location("prod", ROOT / "Scripts/build-production-brirs.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


prod = load_prod()


# --- HRTF --------------------------------------------------------------------------------------

def direction(az, el):
    az, el = np.radians(az), np.radians(el)
    return np.stack([np.cos(el) * np.sin(az), np.cos(el) * np.cos(az), np.sin(el)], -1)


def read_pcm24(data, path):
    pos = 12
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
        self.files = sorted(RAW.glob("azi_*_ele_*.wav"))
        if not self.files:
            raise SystemExit(f"SADIE-II HRIRs not found in {RAW}")
        digest, dirs = hashlib.sha256(), []
        self.data = []
        for p in self.files:
            _, a, _, e = p.stem.split("_")
            dirs.append((float(a.replace(",", ".")), float(e.replace(",", "."))))
            self.data.append(p.read_bytes())
            digest.update(p.name.encode() + b"\0" + self.data[-1])
        self.digest = digest.hexdigest()
        self.dirs = np.array(dirs)
        self.unit = direction(self.dirs[:, 0], self.dirs[:, 1])
        self.cache = {}

    def raw(self, i):
        return read_pcm24(self.data[i], self.files[i])

    def pair(self, u):
        """(512, 2). Magnitude and arrival are averaged separately, so mirroring does not comb."""
        key = (int(np.argmax(self.unit @ u)), int(np.argmax(self.unit @ (u * np.array([-1.0, 1.0, 1.0])))))
        if key not in self.cache:
            a, b = self.raw(key[0]), self.raw(key[1])[:, ::-1]
            out, f = np.zeros((512, 2)), np.arange(257)
            for ear in (0, 1):
                x, y = np.fft.rfft(a[:, ear], 512), np.fft.rfft(b[:, ear], 512)
                cc = np.fft.irfft(np.fft.rfft(a[:, ear], 8192) * np.conj(np.fft.rfft(b[:, ear], 8192)), N_FFT)
                lag = np.argmax(np.concatenate([cc[-320:], cc[:321]])) - 320
                lag /= 8.0                                        # a arrives this many samples after b
                x *= np.exp(1j * np.pi * f * lag / 512)          # Move both to the mean arrival.
                y *= np.exp(-1j * np.pi * f * lag / 512)
                mag = np.sqrt(0.5 * (abs(x) ** 2 + abs(y) ** 2))
                s = x + y
                out[:, ear] = np.fft.irfft(mag * s / np.maximum(abs(s), 1e-9), 512)
            self.cache[key] = out
        return self.cache[key]

    def diffuse_coherence(self):
        """Interaural coherence of a diffuse field: area-weighted over a 10 degree azimuth grid."""
        n = 2048
        freqs = np.fft.rfftfreq(n, 1 / SR)
        az, el = self.dirs[:, 0], self.dirs[:, 1]
        grid = np.round(az * 10) % 100 == 0
        els = np.unique(el)
        edges = np.concatenate([[-90], (els[1:] + els[:-1]) / 2, [90]])
        area = np.diff(np.sin(np.radians(edges)))
        power, cross = np.zeros((len(freqs), 2)), np.zeros(len(freqs), complex)
        for k, e in enumerate(els):
            if abs(e) < 89:
                idx = np.where(grid & (el == e))[0]
            else:                              # Each pole counts as a single direction.
                idx = np.where(el == e)[0]
                idx = idx[az[idx] == ZENITH_AZIMUTH] if e > 0 else idx[:1]
            for i in idx:
                x = np.fft.rfft(self.raw(i), n, axis=0)
                w = area[k] / len(idx)
                power += w * abs(x) ** 2
                cross += w * x[:, 0] * np.conj(x[:, 1])
        return freqs, (cross / np.sqrt(power[:, 0] * power[:, 1])).real


# --- Filters -----------------------------------------------------------------------------------

def band_curve(values, freqs):
    return np.interp(np.log2(np.maximum(freqs, 20)), np.log2(BANDS), values)


def min_phase(mag, n):
    full = np.fft.irfft(np.log(np.maximum(mag, 1e-6)), n)
    w = np.zeros(n)
    w[0] = w[n // 2] = 1
    w[1:n // 2] = 2
    return np.exp(np.fft.rfft(full * w, n))


def band(x, fc, octaves=1.0):
    """Steep zero-phase band-pass with unit gain in the pass band."""
    n = 2 * len(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    lf = np.log2(np.maximum(f, 1e-3) / fc) / (octaves / 2)
    m = 1 / np.sqrt(1 + np.abs(lf) ** 12)
    return np.fft.irfft(np.fft.rfft(x, n, axis=0) * (m if x.ndim == 1 else m[:, None]), n, axis=0)[:len(x)]


def fade_out(x):
    x[-FADE:] *= np.cos(np.linspace(0, np.pi / 2, FADE))[:, None] ** 2
    return x


# --- Image sources -----------------------------------------------------------------------------

def image_sources(az, el):
    """Geometry of the direct sound (order 0) and every reflection that arrives in time."""
    size, ear = GEOMETRY["size"], np.array(GEOMETRY["listener"])
    radius = GEOMETRY["speaker_radius"]
    src = ear + direction(az, el) * radius
    axis = -direction(az, el)                  # The loudspeaker aims at the listener.
    r = range(-ORDER, ORDER + 1)
    for k in ((x, y, z) for x in r for y in r for z in r):
        order = sum(map(abs, k))
        if order > ORDER:
            continue
        image = np.array([kk * L + (q if kk % 2 == 0 else L - q) for kk, L, q in zip(k, size, src)])
        v = image - ear
        dist = np.linalg.norm(v)
        delay = (dist - radius) / C * SR
        if delay > LIMIT_S * SR:
            continue
        departure = -(v / dist) * np.array([-1 if kk % 2 else 1 for kk in k])
        yield dict(order=order, delay=delay, distance=dist, arrival=v / dist,
                   departure=departure, cos_off_axis=departure @ axis)


def render_early(head, room, paths):
    """Sum of image sources, (N_EARLY, 2), and the octave-band gain of each path."""
    freqs = np.fft.rfftfreq(N_EARLY, 1 / SR)
    wall = min_phase(band_curve(room["wall_gain"], freqs), N_EARLY)
    power = band_curve(DIRECTIVITY_POWER, freqs)
    out, gains = np.zeros((N_EARLY // 2 + 1, 2), complex), []
    for p in paths:
        g = wall ** p["order"] * GEOMETRY["speaker_radius"] / p["distance"]
        if p["order"]:
            g = g * np.maximum((1 + p["cos_off_axis"]) / 2, .03) ** power
        gains.append(np.interp(BANDS, freqs, abs(g)))
        h = np.fft.rfft(head.pair(p["arrival"]), N_EARLY, axis=0)
        out += h * (g * np.exp(-2j * np.pi * freqs / SR * p["delay"]))[:, None]
    return np.fft.irfft(out, N_EARLY, axis=0), np.array(gains)


def place(early, peak):
    """Moves the direct-sound peak to DIRECT."""
    out = np.zeros((FRAMES, 2))
    at = max(0, DIRECT - peak)
    out[at:at + N_EARLY] = early[max(0, peak - DIRECT):][:N_EARLY]
    return out


# --- Tail --------------------------------------------------------------------------------------

def noise_carrier(seed, coherence):
    """Stationary, octave-weighted noise with diffuse-field ear correlation, (FRAMES, 2)."""
    rng = np.random.default_rng(seed)
    f = np.fft.rfftfreq(N_FFT, 1 / SR)
    smooth = np.convolve(np.pad(coherence[1], 2, "edge"), np.ones(5) / 5, "valid")
    coh = np.interp(f, coherence[0], smooth)
    coh = np.where(f < 150, np.maximum(coh, .97), coh)
    p, q = (np.fft.rfft(rng.standard_normal(N_FFT)) for _ in range(2))
    a, b = np.sqrt((1 + coh) / 2), np.sqrt((1 - coh) / 2)
    ears = [a * p + b * q, a * p - b * q]
    t = np.arange(FRAMES) / SR
    out = np.zeros((FRAMES, 2))
    shape = 1 / np.sqrt(1 + (f / 9000.) ** 2) * (1 - np.exp(-(f / 45.) ** 2))
    lf = np.log2(np.maximum(f, 1) / BANDS[0])
    rt = 1e3                                   # Practically flat; the envelope is fitted later.
    for i in range(len(BANDS)):
        w = np.clip(1 - abs(lf - i), 0, 1)
        w = np.where((i == 0) & (lf < 0), 1, w)
        w = np.where((i == len(BANDS) - 1) & (lf > i), 1, w)
        m = np.sin(np.pi / 2 * w)
        env = 10 ** (-3 * t / rt) / np.sqrt(rt)
        z = np.stack([np.fft.irfft(ears[k] * m * shape, N_FFT)[:FRAMES] * env for k in (0, 1)], -1)
        u = (z[480:] ** 2).sum(0)
        out += z * np.sqrt(u.mean() / u)       # Same energy at both ears in every octave.
    return out


def residual_tail(room, seed, early, coherence):
    """Per octave and 4 ms step, fills what the target decay still lacks after the reflections."""
    noise = noise_carrier(seed, coherence)
    onset = DIRECT_WINDOW[0]
    t = (np.arange(FRAMES) - onset) / SR
    hop = int(.004 * SR)
    kernel = np.ones(hop) / hop
    direct = np.zeros_like(early)
    direct[slice(*DIRECT_WINDOW)] = early[slice(*DIRECT_WINDOW)]
    reflections = early - direct
    out = np.zeros_like(noise)
    for fc, rt in zip(BANDS, room["decay_s"]):
        zb, rb = band(noise, fc), band(reflections, fc)
        e0 = (band(direct, fc) ** 2).sum()
        target = (e0 * 10 ** (room["reflected_db"] / 10) * 13.8 / rt / SR
                  * 10 ** (-6 * np.maximum(t, 0) / rt) * (t > .003))    # energy per sample, both ears
        have = np.convolve((rb ** 2).sum(1), np.hanning(2 * hop) / hop, "same")
        need = np.maximum(target - have, 0)
        gain = np.sqrt(np.convolve(need, kernel, "same") / (zb ** 2).sum(1).mean())
        out += zb * (gain * np.clip((t - .0035) / .001, 0, 1))[:, None]
    return out


# --- Calibration and level ---------------------------------------------------------------------

def calibration_responses(x):
    """Per speaker: flat below 600 Hz (both ears share the filter) plus one common treble trim."""
    count = x.shape[1] // 2
    f = np.fft.rfftfreq(N_FFT, 1 / SR)
    grid = 1000.0 * 2.0 ** (np.arange(-72, 53) / 12.0)           # 15.6 Hz to 19 kHz, 1/12 octave
    spec = np.fft.rfft(x, N_FFT, axis=0)

    def smooth(p):
        return np.array([p[(f >= c / 2 ** (1 / 6)) & (f < c * 2 ** (1 / 6))].mean() for c in grid])

    level = np.array([smooth((abs(spec[:, 2 * i:2 * i + 2]) ** 2).sum(1)) for i in range(count)])
    ref = level[:, (grid >= 500) & (grid <= 2000)].mean(1, keepdims=True)
    rel = 10 * np.log10(level / ref)
    high = np.clip(-10 * np.log10((level / ref).mean(0)), -2.0, 2.0)
    high *= np.clip(np.log2(grid / 1500.0), 0, 1) * np.clip(np.log2(19000.0 / grid) / 0.4, 0, 1)
    low_weight = np.clip(np.log2(600.0 / grid), 0, 1) * np.clip(np.log2(grid / 20.0) / 0.6, 0, 1)
    out = []
    for i in range(count):
        low = np.clip(-rel[i], -6.0, 9.0) * low_weight
        db = np.interp(np.log2(np.maximum(f, 1.0)), np.log2(grid), low + high)
        out.append(min_phase(10 ** (db / 20), N_FFT))
    return out


def apply_responses(x, responses):
    spec = np.fft.rfft(x, N_FFT, axis=0)
    for i, h in enumerate(responses):
        spec[:, 2 * i:2 * i + 2] *= h[:, None]
    return fade_out(np.fft.irfft(spec, N_FFT, axis=0)[:FRAMES])


def front_gain(x):
    """Same level rule as the production builder: L+R pink-weighted 150 Hz-6 kHz power equals 1."""
    nfft = 32768
    freqs = np.fft.rfftfreq(nfft, 1.0 / SR)
    h = [np.abs(np.fft.rfft(x[:, c], nfft)) ** 2 for c in range(4)]
    total = 0.5 * (h[0] + h[1] + h[2] + h[3])
    m = (freqs >= 150.0) & (freqs <= 6000.0)
    w = 1.0 / freqs[m]
    return float(1.0 / np.sqrt(max(float(np.sum(w * total[m]) / np.sum(w)), 1e-18)))


def finish(filtered, gain):
    return (filtered.astype(np.float32) * gain).astype(np.float32)


# --- Build -------------------------------------------------------------------------------------

def build_room(head, coherence, room):
    peak = int(np.argmax(abs(head.pair(direction(30.0, 0.0))[:, 0])))
    early = np.zeros((len(SPEAKERS), FRAMES, 2))
    tail = np.zeros_like(early)
    table = []
    for i, (_, az, el, seed) in enumerate(SPEAKERS):
        paths = list(image_sources(float(az), float(el)))
        summed, gains = render_early(head, room, paths)
        early[i] = place(summed, peak)
        tail[i] = residual_tail(room, seed, early[i], coherence)
        table += [dict(p, speaker=i, band_gain=g) for p, g in zip(paths, gains) if p["order"]]
    mixed = fade_out(np.concatenate(list(early + tail), axis=1))
    responses = calibration_responses(mixed)
    filtered = apply_responses(mixed, responses)
    gain = front_gain(filtered.astype(np.float32))
    parts = dict(early=early, tail=tail, responses=responses, gain=gain, table=table, peak=peak)
    return finish(filtered, gain), parts


def room_json(head, name, parts):
    room = ROOMS[name]
    return dict(
        name=name, script="build-virtual-rooms.py", script_version=VERSION,
        coordinates="x left, y front, z up; azimuth counterclockwise from front; degrees; metres",
        sample_rate=SR, frames=FRAMES, direct_sample=DIRECT, speed_of_sound=C,
        size_xyz=GEOMETRY["size"], listener_xyz=GEOMETRY["listener"],
        speaker_radius=GEOMETRY["speaker_radius"], bands_hz=BANDS,
        wall_reflection_gain=room["wall_gain"], target_decay_s=room["decay_s"],
        target_reflected_db=room["reflected_db"],
        directivity=dict(model="max((1+cos)/2, 0.03) ** p; reflections only", p=DIRECTIVITY_POWER),
        image_order=ORDER, image_limit_s=LIMIT_S,
        hrir_peak_sample=parts["peak"], direct_window=DIRECT_WINDOW,
        tail_entry="starts 3.5 ms after direct_window[0], 1 ms ramp",
        fade_out_samples=FADE,
        synthesis="(direct_and_reflections + tail) * fade; rfft(n=65536) * rfft(filter); keep frames; "
                  "fade; float32; * final_gain. fade = cos(linspace(0, pi/2, fade_out_samples))**2",
        final_gain=parts["gain"],
        speakers=[dict(name=n, azimuth=a, elevation=e, distance=GEOMETRY["speaker_radius"], seed=s)
                  for n, a, e, s in SPEAKERS],
        hrtf=dict(dataset="SADIE II, subject D1 (Neumann KU100), HRIR WAV 48 kHz 24 bit",
                  version="not stated in the local files; Zenodo record 12092466",
                  files=len(head.files), sha256_of_sorted_names_and_bytes=head.digest,
                  license="Apache License 2.0", diffuse_field_equalized="as shipped"),
    )


def save_room_data(folder, head, name, parts):
    folder.mkdir(exist_ok=True)
    (folder / "room.json").write_text(json.dumps(room_json(head, name, parts), indent=2) + "\n")
    table = parts["table"]
    column = lambda key: np.array([row[key] for row in table])
    np.savez(folder / "reflections.npz", speaker=column("speaker"), order=column("order"),
             delay_s=column("delay") / SR, delay_samples=column("delay"), distance=column("distance"),
             arrival=column("arrival"), departure=column("departure"),
             off_axis_deg=np.degrees(np.arccos(np.clip(column("cos_off_axis"), -1, 1))),
             cos_off_axis=column("cos_off_axis"), band_gain=column("band_gain"), bands_hz=np.array(BANDS))
    np.savez(folder / "components.npz", direct_and_reflections=parts["early"], tail=parts["tail"])
    np.savez(folder / "calibration.npz",
             filters=np.array([np.fft.irfft(h, N_FFT) for h in parts["responses"]]),
             final_gain=np.float64(parts["gain"]))


NOTICE = """These impulse responses and room data are derived from the SADIE II database
(University of York, https://www.york.ac.uk/sadie-project/database.html,
https://zenodo.org/records/12092466), subject D1, Neumann KU100 HRIRs,
licensed under the Apache License, Version 2.0
(http://www.apache.org/licenses/LICENSE-2.0).

The data has been modified: left/right symmetrization of the head responses, addition of
simulated room reflections and a synthetic reverberation tail, per-speaker equalization
and level normalization.
"""


def outputs(out):
    files = [out / "NOTICE.txt"]
    for name in ROOMS:
        files.append(out / f"{name}.wav")
        files += [out / name / f for f in ("room.json", "reflections.npz", "components.npz", "calibration.npz")]
    return files


def build(out, overwrite):
    if out.resolve().is_relative_to(SUPPORT.resolve()):
        raise SystemExit("Refusing to write into the live AudioStage data directory.")
    existing = [p for p in outputs(out) if p.exists()]
    if existing and not overwrite:
        raise SystemExit(f"Refusing to overwrite {existing[0]} (use --overwrite)")
    out.mkdir(parents=True, exist_ok=True)
    head = Head()
    coherence = head.diffuse_coherence()
    for name, room in ROOMS.items():
        y, parts = build_room(head, coherence, room)
        path = out / f"{name}.wav"
        path.unlink(missing_ok=True)           # The WAV writer only creates new files.
        prod.write_wav_f32(path, SR, y)
        save_room_data(out / name, head, name, parts)
        print(f"wrote {path.name} and {name}/")
    (out / "NOTICE.txt").write_text(NOTICE)


# --- Verify ------------------------------------------------------------------------------------

def db(p):
    return 10 * np.log10(np.maximum(p, 1e-30))


def decay_t20(x):
    e = np.cumsum((x ** 2).sum(-1)[::-1])[::-1]
    d = 10 * np.log10(e / e[0] + 1e-30)
    a, b = np.argmax(d <= -5), np.argmax(d <= -25)
    return -60 / np.polyfit(np.arange(a, b) / SR, d[a:b], 1)[0]


def metrics(y):
    y = y.astype(float)
    f = np.fft.rfftfreq(N_FFT, 1 / SR)

    def level(x, channels, fc):
        m = (f > fc / 2 ** (1 / 6)) & (f < fc * 2 ** (1 / 6))
        return db(sum((abs(np.fft.rfft(x[:, c], N_FFT)) ** 2)[m].mean() for c in channels))

    low = [50, 63, 80, 100, 125, 160, 200, 250, 315, 500]
    phantom, centre = y[:, 0:2] + y[:, 2:4], y[:, 4:6]
    speakers = [level(y, (0, 1), q) - level(y, (2, 3), q) for q in low]
    print("  (d) L-R speaker level, 50-500 Hz (dB): " + " ".join(f"{v:+.2f}" for v in speakers))
    for label, x in (("phantom centre", phantom), ("centre speaker", centre)):
        octave = [float(db((band(x, q)[:, 0] ** 2).sum() / (band(x, q)[:, 1] ** 2).sum()))
                  for q in (250, 500, 1000, 2000, 4000)]
        print(f"      ear difference {label}, 250-4k (dB): " + " ".join(f"{v:+.2f}" for v in octave))
        print(f"      ear difference {label}, 50-500 Hz (dB): "
              + " ".join(f"{level(x, (0,), q) - level(x, (1,), q):+.2f}" for q in low))
    left = y[:, 0:2]
    onset = int(np.argmax(abs(left[:, 0]) >= abs(left[:, 0]).max() * .1))
    energy = (left ** 2).sum(1)
    reflected = db(energy[onset + 120:onset + int(.08 * SR)].sum() / energy[:onset + 120].sum())
    print(f"      T20 at 1 kHz {decay_t20(band(left, 1000, 2.0)):.3f} s | reflected/direct {reflected:.2f} dB"
          f" | peak {abs(y).max():.4f} | all finite {np.isfinite(y).all()}")


def rebuild_reflections(head, folder, info):
    """Re-renders direct sound plus the reflections listed in the saved table."""
    room = dict(wall_gain=info["wall_reflection_gain"])
    t = np.load(folder / "reflections.npz")
    out = []
    for i, s in enumerate(info["speakers"]):
        d = direction(float(s["azimuth"]), float(s["elevation"]))
        paths = [dict(order=0, delay=0.0, distance=info["speaker_radius"], arrival=d, cos_off_axis=1.0)]
        paths += [dict(order=int(t["order"][j]), delay=t["delay_samples"][j], distance=t["distance"][j],
                       arrival=t["arrival"][j], cos_off_axis=t["cos_off_axis"][j])
                  for j in np.where(t["speaker"] == i)[0]]
        out.append(place(render_early(head, room, paths)[0], info["hrir_peak_sample"]))
    return np.array(out), len(t["speaker"])


def verify(out, reference):
    head, ok = Head(), True
    for name in ROOMS:
        folder, path = out / name, out / f"{name}.wav"
        y = prod.read_wav_f32(path)[1]
        approved = reference / APPROVED[name]
        ref = prod.read_wav_f32(approved)[1]
        diff = float(abs(y.astype(float) - ref).max()) if y.shape == ref.shape else float("inf")
        same = path.read_bytes() == approved.read_bytes()
        print(f"{name}\n  (a) vs {approved.name}: max sample difference {diff:.3g}, byte identical {same}")
        ok &= diff <= 1e-6

        info = json.loads((folder / "room.json").read_text())
        parts = np.load(folder / "components.npz")
        cal = np.load(folder / "calibration.npz")
        early, tail = parts["direct_and_reflections"], parts["tail"]
        mixed = fade_out(np.concatenate(list(early + tail), axis=1))
        again = finish(apply_responses(mixed, [np.fft.rfft(h) for h in cal["filters"]]), float(cal["final_gain"]))
        diff = float(abs(again.astype(float) - y).max())
        print(f"  (b) resynthesis from saved parts: max difference {diff:.3g}")
        ok &= diff <= 1e-5

        rebuilt, count = rebuild_reflections(head, folder, info)
        err = rebuilt - early
        print(f"  (c) {count} reflections rebuilt from the table: max difference {abs(err).max():.3g},"
              f" error energy {db((err ** 2).sum() / (early ** 2).sum()):.0f} dB")
        metrics(y)
    print("PASS" if ok else "FAIL")
    if not ok:
        raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser(description="Build or verify the Studio and Cinema virtual rooms.")
    parser.add_argument("--out", type=Path, default=ROOT / "build/candidates/virtual-rooms")
    parser.add_argument("--overwrite", action="store_true", help="replace existing outputs")
    parser.add_argument("--verify", action="store_true", help="check existing outputs; writes nothing")
    parser.add_argument("--reference", type=Path, default=ROOT / "build/research/virtual-rooms",
                        help="directory with the approved listening files (read only)")
    args = parser.parse_args()
    if args.verify:
        verify(args.out, args.reference)
    else:
        build(args.out, args.overwrite)


if __name__ == "__main__":
    main()
