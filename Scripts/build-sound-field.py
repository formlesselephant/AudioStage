#!/usr/bin/env python3
"""Builds a synthetic Atmos sound field (22ch 7.1.4 BRIR, two variants). It is not a room.

Each speaker is the plain KU100 direct sound (bass level-matched only) plus an "environment": ten
early events from a balanced set of directions and a diffuse field, both fitted so that every ear
of every speaker receives the same environment energy per octave. The two variants differ only in
environment level and decay (and in the bass level that balances it); directions, seeds and event
times are shared.

Fixed seeds, so repeated runs give identical bytes. --verify rebuilds in memory, compares with the
files on disk and prints the checks; it writes nothing. Head model, noise, filters, level rule and
WAV writer come from build-virtual-rooms.py. Azimuth is counterclockwise from the front.
"""
import argparse
import importlib.util
import os
import sys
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
SR, FRAMES, DIRECT, N_FFT = vr.SR, vr.FRAMES, vr.DIRECT, vr.N_FFT

# --- Parameter table ---------------------------------------------------------------------------

HEIGHT_ELEVATION = 35.3                                   # Height speakers (virtual rooms use 45).
LEVEL_HZ = [250, 500, 1000, 2000, 4000, 8000]
VARIANTS = {   # Environment energy per ear re. the mean direct energy per ear (dB), T60 at 1 kHz.
    "Trial - Field Light": dict(level_db=[-10, -9, -9, -10, -12, -14], t60=.25),
    "Trial - Field Full": dict(level_db=[-7, -6, -6.5, -8, -10, -12], t60=.35),
}
SLOPE_ABOVE_8K = -2.0                                     # dB per octave.
T60_HZ, T60_SCALE = [250, 1000, 8000], [1.15, 1.0, .75]
HIGHPASS_HZ, HIGHPASS_ORDER = 140.0, 4                    # Environment only, Butterworth magnitude.
EARLY_SHARE = .35                                         # Rest of each octave is the diffuse field.
# Early events come in left/right pairs: azimuth range, elevation range, energy weight.
EVENT_GROUPS = [
    ("front", (35, 45), (-8, 8), .8),
    ("side", (70, 100), (-8, 8), 1.0),
    ("side", (70, 100), (-8, 8), 1.0),
    ("rear", (130, 160), (-8, 8), .8),
    ("upper", (60, 90), (40, 50), .7),
]
EVENT_START_S, EVENT_SLOT_S = .010, .003                  # One event per slot, 10-40 ms.
EVENT_BURST_S = (.001, .003)
EVENT_DECAY_DB_PER_S = 130.0
DIFFUSE_FADE_S = (.020, .035)
NOISE_SEED, EVENT_SEED = 5200, 5300                       # Plus the speaker index.
BASS_FLAT_HZ, BASS_END_HZ, BASS_MAX_DB = 200.0, 350.0, 12.0
COMMON_EQ = ([1000, 2000, 4000, 8000], [0.0, .8, 1.6, 1.6])

OCTAVES = [125, 250, 500, 1000, 2000, 4000, 8000, 16000]
ENV_ONSET = DIRECT + int(EVENT_START_S * SR) - 96         # Before this the output is direct only.
F = np.fft.rfftfreq(N_FFT, 1 / SR)
LOGF = np.log2(np.maximum(F, 1.0))

NOTICE = """These impulse responses are derived from the SADIE II database
(University of York, https://www.york.ac.uk/sadie-project/database.html,
https://zenodo.org/records/12092466), subject D1, Neumann KU100 HRIRs,
licensed under the Apache License, Version 2.0
(http://www.apache.org/licenses/LICENSE-2.0).

The data has been modified: left/right symmetrization of the head responses, bass level
matching per speaker, addition of a synthetic sound field (early events and diffuse noise;
not a measured or simulated room), a common treble shelf and level normalization.
"""


def speakers():
    return [(n, az, HEIGHT_ELEVATION if el else 0) for n, az, el, _ in vr.SPEAKERS]


def db(p):
    return 10 * np.log10(np.maximum(p, 1e-30))


def octave(fc, width=1.0):
    return (F >= fc * 2 ** (-width / 2)) & (F < fc * 2 ** (width / 2))


def filt(x, response):
    """Applies a half-spectrum response to (frames, ears) and keeps FRAMES."""
    return np.fft.irfft(np.fft.rfft(x, N_FFT, axis=0) * response[:, None], N_FFT, axis=0)[:FRAMES]


# --- Direct sound ------------------------------------------------------------------------------

def sphere_power(head):
    """D0: area-weighted HRIR power over the sphere, both ears summed (same grid as the coherence)."""
    az, el = head.dirs[:, 0], head.dirs[:, 1]
    grid = np.round(az * 10) % 100 == 0
    els = np.unique(el)
    edges = np.concatenate([[-90], (els[1:] + els[:-1]) / 2, [90]])
    area = np.diff(np.sin(np.radians(edges)))
    total = np.zeros(len(F))
    for k, e in enumerate(els):
        if abs(e) < 89:
            idx = np.where(grid & (el == e))[0]
        else:
            idx = np.where(el == e)[0]
            idx = idx[az[idx] == vr.ZENITH_AZIMUTH] if e > 0 else idx[:1]
        for i in idx:
            total += area[k] / len(idx) * (abs(np.fft.rfft(head.raw(i), N_FFT, axis=0)) ** 2).sum(1)
    return total / area.sum()


def direct_sound(head, level_db):
    """Bass is matched to the midrange INCLUDING the environment, which itself has no bass; matching
    it to the direct sound alone would leave the steady-state bass 1 to 1.5 dB short."""
    peak = int(np.argmax(abs(head.pair(vr.direction(30.0, 0.0))[:, 0])))
    mid = np.interp(LOGF, np.log2(LEVEL_HZ), 1 + 10 ** (np.array(level_db) / 10))
    ref = np.mean([((abs(np.fft.rfft(head.pair(vr.direction(float(az), float(el))), N_FFT, axis=0)) ** 2)
                    .sum(1) * mid)[(F >= 500) & (F <= 2000)].mean() for _, az, el in speakers()])
    # 1 below BASS_FLAT_HZ, raised cosine in log f to 0 at BASS_END_HZ, and fading out below 20 Hz.
    upper = np.clip((LOGF - np.log2(BASS_FLAT_HZ)) / np.log2(BASS_END_HZ / BASS_FLAT_HZ), 0, 1)
    weight = np.cos(np.pi / 2 * upper) ** 2 * np.clip(LOGF - np.log2(10.0), 0, 1)
    out, boosts = np.zeros((len(vr.SPEAKERS), FRAMES, 2)), []
    for i, (_, az, el) in enumerate(speakers()):
        h = head.pair(vr.direction(float(az), float(el)))
        placed = np.zeros((FRAMES, 2))
        at = max(0, DIRECT - peak)
        part = h[max(0, peak - DIRECT):]
        placed[at:at + len(part)] = part
        power = (abs(np.fft.rfft(h, N_FFT, axis=0)) ** 2).sum(1)
        gain = np.minimum(db(ref / np.maximum(power, 1e-30)), BASS_MAX_DB) * weight
        boosts.append(float(gain.max()))
        out[i] = filt(placed, vr.min_phase(10 ** (gain / 20), N_FFT))
    return out, boosts


# --- Environment -------------------------------------------------------------------------------

def early_events(head, index):
    """Ten events as separate (FRAMES, 2) signals. Identical for both variants."""
    rng = np.random.default_rng(EVENT_SEED + index)
    events = [(sign * rng.uniform(*az), rng.uniform(*el), w)
              for _, az, el, w in EVENT_GROUPS for sign in (1, -1)]
    order = rng.permutation(len(events))
    out = np.zeros((len(events), FRAMES, 2))
    for slot, j in enumerate(order):
        az, el, weight = events[j]
        t = EVENT_START_S + EVENT_SLOT_S * (slot + rng.uniform(.05, .95))
        h = head.pair(vr.direction(az % 360, el))
        n = int(rng.uniform(*EVENT_BURST_S) * SR)
        burst = rng.standard_normal(n) * 10 ** (-np.arange(n) / n)      # -20 dB over the burst
        burst /= np.sqrt((burst ** 2).sum())
        x = np.stack([np.convolve(h[:, ear], burst) for ear in (0, 1)], -1)
        x *= np.sqrt(weight) * 10 ** (-EVENT_DECAY_DB_PER_S * (t - EVENT_START_S) / 20)
        at = DIRECT + int(round(t * SR)) - int(np.argmax(abs(h).max(1)))
        out[slot, at:at + len(x)] = x
    return out


def diffuse_field(index, coherence, t60_1k):
    noise = vr.noise_carrier(NOISE_SEED + index, coherence)
    spec = np.fft.rfft(noise, N_FFT, axis=0)
    t = (np.arange(FRAMES) - DIRECT) / SR
    a, b = DIFFUSE_FADE_S
    fade = np.sin(np.pi / 2 * np.clip((t - a) / (b - a), 0, 1)) ** 2
    lf = np.log2(np.maximum(F, 1.0) / OCTAVES[0])
    out = np.zeros((FRAMES, 2))
    for i, fc in enumerate(OCTAVES):              # Weights sum to one; each octave decays by itself.
        w = np.clip(1 - abs(lf - i), 0, 1)
        w = np.where((i == 0) & (lf < 0), 1, w)
        w = np.where((i == len(OCTAVES) - 1) & (lf > i), 1, w)
        rt = t60_1k * np.interp(np.log2(fc), np.log2(T60_HZ), T60_SCALE)
        part = np.fft.irfft(spec * w[:, None], N_FFT, axis=0)[:FRAMES]
        out += part * (fade * 10 ** (-3 * np.maximum(t, 0) / rt))[:, None]
    return out


def smooth_curve(gains):
    """dB values at the octave centres, joined by half-cosine steps in log f."""
    pos = np.clip(LOGF - np.log2(OCTAVES[0]), 0, len(OCTAVES) - 1)
    i = np.minimum(pos.astype(int), len(OCTAVES) - 2)
    s = (1 - np.cos(np.pi * (pos - i))) / 2
    g = np.asarray(gains)
    return g[i] * (1 - s) + g[i + 1] * s


def fit(x, target, base):
    """Minimum-phase correction per ear so octaves 250 Hz up reach the target energy."""
    out = np.zeros_like(x)
    masks = [octave(fc) for fc in OCTAVES]
    for ear in (0, 1):
        power = abs(np.fft.rfft(x[:, ear], N_FFT) * base) ** 2
        gains = np.zeros(len(OCTAVES))
        for _ in range(40):
            shaped = power * 10 ** (smooth_curve(gains) / 10)
            gains[1:] += db(target[1:] / np.array([shaped[m].sum() for m in masks[1:]]))
            gains[0] = gains[1]
        response = vr.min_phase(10 ** (smooth_curve(gains) / 20) * base, N_FFT)
        out[:, ear] = filt(x[:, ear:ear + 1], response)[:, 0]
    out[:ENV_ONSET] = 0                                    # Numerical noise of the FFT only.
    return out


def target_energy(direct, level_db):
    """Per octave: mean direct energy per ear over the speakers, lowered by the variant's level."""
    spec = abs(np.fft.rfft(direct, N_FFT, axis=1)) ** 2
    mean = spec.mean((0, 2))
    levels = [level_db[0]] + level_db + [level_db[-1] + SLOPE_ABOVE_8K]
    return np.array([mean[octave(fc)].sum() for fc in OCTAVES]) * 10 ** (np.array(levels) / 10)


def environment(head, coherence, direct, variant):
    target = target_energy(direct, variant["level_db"])
    highpass = 1 / np.sqrt(1 + (HIGHPASS_HZ / np.maximum(F, 1e-3)) ** (2 * HIGHPASS_ORDER))
    flat = np.ones(len(F))
    out, loudest, shares = np.zeros_like(direct), -np.inf, []
    for i in range(len(direct)):
        events = early_events(head, i)
        early = fit(events.sum(0), target * EARLY_SHARE, highpass)
        diffuse = fit(diffuse_field(i, coherence, variant["t60"]), target * (1 - EARLY_SHARE), highpass)
        out[i] = fit(early + diffuse, target, flat)
        e, d = (abs(np.fft.rfft(x, N_FFT, axis=0)) ** 2 for x in (early, diffuse))
        shares.append([e[octave(fc)].sum() / (e[octave(fc)].sum() + d[octave(fc)].sum()) for fc in LEVEL_HZ])
        # Level of single events: apply the net gain of the two early fits, per ear and octave.
        raw = abs(np.fft.rfft(events.sum(0), N_FFT, axis=0)) ** 2
        early_spec = abs(np.fft.rfft(early, N_FFT, axis=0)) ** 2
        final = abs(np.fft.rfft(out[i], N_FFT, axis=0)) ** 2
        mix = abs(np.fft.rfft(early + diffuse, N_FFT, axis=0)) ** 2
        gain = np.ones_like(raw)
        for fc in OCTAVES:
            m = octave(fc)
            gain[m] = early_spec[m].sum(0) / raw[m].sum(0) * final[m].sum(0) / mix[m].sum(0)
        band = (F >= 140) & (F < 22627)
        reference = (abs(np.fft.rfft(direct[i], N_FFT, axis=0)) ** 2)[band].sum()
        for e in events:
            energy = ((abs(np.fft.rfft(e, N_FFT, axis=0)) ** 2) * gain)[band].sum()
            loudest = max(loudest, float(db(energy / reference)))
    return out, loudest, np.mean(shares, 0)


# --- Build -------------------------------------------------------------------------------------

def common_response():
    grid = np.arange(np.log2(20), np.log2(24000), 1 / 48)
    curve = np.interp(grid, np.log2(COMMON_EQ[0]), COMMON_EQ[1])
    width = 16                                             # Rounds the corners over 1/3 octave.
    window = np.hanning(width + 1) / np.hanning(width + 1).sum()
    curve = np.convolve(np.pad(curve, width // 2, "edge"), window, "valid")
    return vr.min_phase(10 ** (np.interp(LOGF, grid, curve) / 20), N_FFT)


def render():
    head = vr.Head()
    coherence = head.diffuse_coherence()
    d0 = sphere_power(head)
    common = common_response()
    results, boosts = {}, None
    for name, variant in VARIANTS.items():
        direct, boosts = direct_sound(head, variant["level_db"])
        shared = np.array([filt(x, common) for x in direct])
        env, loudest, shares = environment(head, coherence, direct, variant)
        env = np.array([filt(x, common) for x in env])
        env[:, :ENV_ONSET] = 0
        mixed = np.concatenate(list(shared + env), axis=1)
        mixed = vr.fade_out(mixed)
        gain = vr.front_gain(mixed.astype(np.float32))
        known = vr.fade_out(np.concatenate(list(shared), axis=1))
        results[name] = dict(y=vr.finish(mixed, gain), direct=known * gain, gain=gain, loudest=loudest, shares=shares)
    return head, coherence, d0, boosts, results


def build(out, overwrite):
    if out.resolve().is_relative_to(vr.SUPPORT.resolve()):
        raise SystemExit("Refusing to write into the live AudioStage data directory.")
    paths = [out / f"{name}.wav" for name in VARIANTS] + [out / "NOTICE.txt"]
    existing = [p for p in paths if p.exists()]
    if existing and not overwrite:
        raise SystemExit(f"Refusing to overwrite {existing[0]} (use --overwrite)")
    out.mkdir(parents=True, exist_ok=True)
    results = render()[4]
    for name, result in results.items():
        path = out / f"{name}.wav"
        path.unlink(missing_ok=True)                       # The WAV writer only creates new files.
        vr.prod.write_wav_f32(path, SR, result["y"])
        print(f"wrote {path}")
    (out / "NOTICE.txt").write_text(NOTICE)


# --- Verify ------------------------------------------------------------------------------------

def row(label, values, fmt="{:+6.2f}"):
    print(f"  {label:<34}" + " ".join(fmt.format(v) for v in values))


def verify(out):
    head, coherence, d0, boosts, results = render()
    print("Measured HRIR used (azimuth/elevation; second = mirror partner)")
    for (name, az, el), boost in zip(speakers(), boosts):
        u = vr.direction(float(az), float(el))
        a = head.dirs[np.argmax(head.unit @ u)]
        b = head.dirs[np.argmax(head.unit @ (u * np.array([-1.0, 1.0, 1.0])))]
        print(f"  {name:<4} want {az}/{el}: {a[0]:g}/{a[1]:g}, {b[0]:g}/{b[1]:g}; max bass boost {boost:.1f} dB")

    d0_oct = np.array([d0[octave(fc)].mean() for fc in OCTAVES])
    rel = db(d0_oct / d0_oct[3])
    print("D0 re 1 kHz, 125..16k")
    row("D0", rel)
    worst = np.max(abs(rel[1:7]))
    print(f"  250-8k worst deviation {worst:.2f} dB" + ("  *** EXCEEDS 1 dB ***" if worst > 1 else ""))

    for name, res in results.items():
        path = out / f"{name}.wav"
        y = vr.prod.read_wav_f32(path)[1]
        same = y.shape == res["y"].shape and y.tobytes() == res["y"].tobytes()
        y = y.astype(float)
        direct, env = res["direct"], y - res["direct"]
        n = len(vr.SPEAKERS)
        per = lambda x, i: x[:, 2 * i:2 * i + 2]
        power = lambda x: np.array([abs(np.fft.rfft(per(x, i), N_FFT, axis=0)) ** 2 for i in range(n)])
        pt, pd, pe = power(y), power(direct), power(env)
        print(f"\n{name}")
        print(f"  peak {abs(y).max():.4f}, finite {np.isfinite(y).all()}, {y.shape[0]} frames x {y.shape[1]} ch, "
              f"identical to a fresh render {same}")
        peaks = [int(np.argmax(abs(per(y, i)[:ENV_ONSET]).max(1))) for i in range(n)]
        row("direct peak sample per speaker", peaks, "{:d}")
        mirror = [("L", "R"), ("C", "C"), ("Ls", "Rs"), ("Lrs", "Rrs"), ("Ltf", "Rtf"), ("Ltr", "Rtr")]
        names = [s[0] for s in vr.SPEAKERS]
        diff = max(float(abs(per(x, names.index(a))[:end] - per(x, names.index(b))[:end, ::-1]).max())
                   for a, b in mirror for x, end in ((direct, FRAMES), (y, ENV_ONSET)))
        print(f"  direct mirror max difference {diff:.3g}; loudest early event {res['loudest']:.1f} dB re direct")

        level = VARIANTS[name]["level_db"]
        mean_d = pd.mean((0, 2))
        ratio = np.array([[db(pe[i][octave(fc)].sum(0) / mean_d[octave(fc)].sum()) for fc in LEVEL_HZ]
                          for i in range(n)])
        print("  -- environment/direct per octave      250    500     1k     2k     4k     8k")
        row("target", level)
        row("average over speakers and ears", db((10 ** (ratio / 10)).mean((0, 2))))
        row("lowest ear", ratio.min((0, 2)))
        row("highest ear", ratio.max((0, 2)))

        row("early events share, % (design 35)", 100 * res["shares"], "{:6.1f}")
        env80 = [float((per(env, i)[:DIRECT + int(.08 * SR)] ** 2).sum() / (per(env, i) ** 2).sum()) for i in range(n)]
        t20 = [vr.decay_t20(vr.band(per(env, i), 1000, 1.0)) for i in range(n)]
        print(f"  first 80 ms share of environment {100 * np.mean(env80):.0f} % ({100 * min(env80):.0f}-"
              f"{100 * max(env80):.0f}); T20 at 1 kHz {np.mean(t20):.3f} s ({min(t20):.3f}-{max(t20):.3f})")

        print("  -- response, -0.8 dB/oct added        125    250    500     1k     2k     4k     8k")
        tilt = -0.8 * np.log2(np.array(OCTAVES[:7]) / 1000)
        for label, p in (("direct", pd), ("total", pt)):
            m = p.sum(2).mean(0) / res["gain"] ** 2
            values = db(np.array([m[octave(fc)].mean() for fc in OCTAVES[:7]]) / d0_oct[:7]) + tilt
            row(label + " re D0", values)
            row(label + " re D0, 1 kHz = 0", values - values[3])
        low = [1000 * 2 ** (k / 3) for k in range(-13, -7)]          # 50-160 Hz
        ref = d0[(F >= 500) & (F <= 2000)].mean() * res["gain"] ** 2
        eq = abs(common_response()) ** 2
        flat = [db(pd[i].sum(1)[octave(fc, 1 / 3)].mean() / (ref * eq[octave(fc, 1 / 3)].mean()))
                for i in range(n) for fc in low]
        print(f"  direct, 50-160 Hz per speaker re the D0 500-2000 Hz mean: {min(flat):+.2f} to {max(flat):+.2f} dB")

        print("  -- environment coherence              125    250    500     1k     2k     4k     8k")
        target = np.interp(F, coherence[0], coherence[1])
        target = np.where(F < 150, np.maximum(target, .97), target)
        spec = [np.fft.rfft(per(env, i), N_FFT, axis=0) for i in range(n)]
        coh = [np.mean([(s[m, 0] * np.conj(s[m, 1])).sum().real / np.sqrt((abs(s[m]) ** 2).sum(0).prod())
                        for s in spec]) for m in map(octave, OCTAVES[:7])]
        row("diffuse target", [target[octave(fc)].mean() for fc in OCTAVES[:7]])
        row("measured (mean of speakers)", coh)

        print("  -- left ear minus right ear           250    500     1k     2k     4k")
        for label, x in (("total", y), ("direct", direct)):
            for source, sig in (("phantom L+R", per(x, 0) + per(x, 1)), ("centre", per(x, 2))):
                p = abs(np.fft.rfft(sig, N_FFT, axis=0)) ** 2
                row(f"{label} {source}", [db(p[octave(fc), 0].sum() / p[octave(fc), 1].sum()) for fc in LEVEL_HZ[:5]])

        print("  -- L+R re power sum, 1/3 oct         1.25k   1.6k     2k")
        for label, x in (("total", y), ("direct", direct)):
            row(label, phantom_dip(x))

        third = [1000 * 2 ** (k / 3) for k in range(-6, 10)]
        stats = []
        for i in range(n):
            t, d = pt[i].sum(1), pd[i].sum(1)
            both = np.array([db(t[octave(fc, 1 / 3)].sum() / d[octave(fc, 1 / 3)].sum()) for fc in third])
            ears = np.array([db(pt[i][octave(fc, 1 / 3)].sum(0) / pd[i][octave(fc, 1 / 3)].sum(0)) for fc in third])
            fine = lambda v: np.max(abs(v[1:-1] - (v[:-2] + v[1:-1] + v[2:]) / 3), axis=0)
            stats.append((np.ptp(both), fine(both), ears.max() - ears.min(), np.max(fine(ears)), ears.max()))
        stats = np.array(stats)
        print("  -- total minus direct, 1/3 oct 250-8k (worst speaker)")
        for k, label in enumerate(["both ears: peak-to-peak", "both ears: off 3-band mean", "single ear: peak-to-peak",
                                   "single ear: off 3-band mean", "single ear: largest rise"]):
            i = int(np.argmax(stats[:, k]))
            print(f"  {label:<34}{stats[i, k]:6.2f} dB ({vr.SPEAKERS[i][0]}); median {np.median(stats[:, k]):.2f}")


def phantom_dip(x):
    l, r = (np.fft.rfft(x[:, c:c + 2], N_FFT, axis=0) for c in (0, 2))
    out = []
    for fc in (1250, 1600, 2000):
        m = octave(1000 * 2 ** (round(3 * np.log2(fc / 1000)) / 3), 1 / 3)
        out.append(db((abs(l[m] + r[m]) ** 2).sum() / (abs(l[m]) ** 2 + abs(r[m]) ** 2).sum()))
    return out


def main():
    parser = argparse.ArgumentParser(description="Build or verify the synthetic Atmos sound field.")
    parser.add_argument("--out", type=Path, default=ROOT / "build/candidates/sound-field")
    parser.add_argument("--overwrite", action="store_true", help="replace existing outputs")
    parser.add_argument("--verify", action="store_true", help="check existing outputs; writes nothing")
    args = parser.parse_args()
    if args.verify:
        verify(args.out)
    else:
        build(args.out, args.overwrite)


if __name__ == "__main__":
    main()
