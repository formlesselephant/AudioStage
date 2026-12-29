#!/usr/bin/env python3
"""Builds Hall - WDR C1 / C2 audition candidates (ASH R11) into build/candidates/wdr-311/.

Same chain as the shipped Hall - WDR: candidate build_room (R11, 14ch, 800 ms, 20 ms fade,
HF cap 1.5 dB) followed by the production polish. Sources and the installed file are only read.
The two candidates are level-matched by lowering the louder one. Existing outputs are never
overwritten. Nothing is installed.
"""

import importlib.util
import sys
from pathlib import Path

import numpy as np

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "build/candidates/wdr-311"
INSTALLED = Path.home() / "Library/Application Support/AudioStage/BRIRs/Hall - WDR.wav"
SR = 48000
NFFT = 1 << 17
PAIR = (0, 1, 8, 7)  # FL->L, FL->R, FR->L, FR->R (HeSuVi 14ch)


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), ROOT / "Scripts" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


cand = load("build-candidate-brirs")
prod = load("build-production-brirs")


def build(cfg):
    captured = {}
    # Keep the intermediate in memory: the original writer would overwrite Experiments/.
    cand.write_wav_f32 = lambda path, sr, data: captured.update(x=np.array(data, dtype=np.float32))
    cand.build_room("R11", cfg, "14ch", 800.0, 20.0, Path("in-memory"), hf_max_boost=1.5)
    y = prod.clean_pre_peak(captured["x"], SR, pre_window_ms=0.50, fade_ms=0.25)
    y = prod.balance_front_and_center(y, SR, align_itd=True)
    return prod.normalize_front_autolevel(y, SR)


freqs = np.fft.rfftfreq(NFFT, 1.0 / SR)


def k_weight(f):
    """ITU-R BS.1770 K-weighting power response (48 kHz coefficients)."""
    z = np.exp(-2j * np.pi * f / SR)

    def h(b, a):
        return (b[0] + b[1] * z + b[2] * z * z) / (1.0 + a[0] * z + a[1] * z * z)

    shelf = h((1.53512485958697, -2.69169618940638, 1.19839281085285), (-1.69065929318241, 0.73248077421585))
    high = h((1.0, -2.0, 1.0), (-1.99004745483398, 0.99007225036621))
    return np.abs(shelf * high) ** 2


def spectra(x):
    return [np.fft.rfft(x[:, i].astype(np.float64), NFFT) for i in PAIR]


def pink_db(power, lo, hi, weight=None):
    m = (freqs >= lo) & (freqs <= hi)
    w = 1.0 / freqs[m]
    if weight is not None:
        w = w * weight[m]
    return 10.0 * np.log10(np.sum(w * power[m]) / np.sum(w))


def loudness(x, correlated=False):
    """K-weighted two-ear level of pink noise on L/R, dB relative to dry stereo passthrough."""
    a, b, c, d = spectra(x)
    if correlated:
        p = np.abs(a + c) ** 2 + np.abs(b + d) ** 2
    else:
        p = np.abs(a) ** 2 + np.abs(b) ** 2 + np.abs(c) ** 2 + np.abs(d) ** 2
    return pink_db(p, 20.0, 20000.0, k_weight(freqs)) - 10.0 * np.log10(2.0)


def app_auto_gain_db(x):
    """Mirrors BRIRLibrary.computeFrontBroadbandAutoLevelGain at Full tail."""
    p = 0.5 * sum(np.abs(s) ** 2 for s in spectra(x))
    return 20.0 * np.log10(0.6683439175686146) - pink_db(p, 150.0, 6000.0)


def decay(energy, lo_db):
    edc = np.cumsum(energy[::-1])[::-1]
    db = 10.0 * np.log10(edc / edc[0] + 1e-30)
    i = np.where((db <= -5.0) & (db >= lo_db))[0]
    t = i / SR
    slope, icpt = np.polyfit(t, db[i], 1)
    r2 = 1.0 - np.sum((db[i] - slope * t - icpt) ** 2) / np.sum((db[i] - db[i].mean()) ** 2)
    return -60.0 / slope, r2


def early_late(energy):
    cut = int(np.argmax(energy)) + int(0.080 * SR)
    return 10.0 * np.log10(energy[:cut].sum() / energy[cut:].sum())


def report(name, x):
    v = x.astype(np.float64)
    a, b, c, d = spectra(x)
    el, er = np.abs(a + c) ** 2, np.abs(b + d) ** 2
    pair = sum(v[:, i] ** 2 for i in PAIR)
    phantom = (v[:, 0] + v[:, 8]) ** 2 + (v[:, 1] + v[:, 7]) ** 2
    ind = 0.5 * sum(np.abs(s) ** 2 for s in (a, b, c, d))
    bands = [pink_db(ind, lo, hi) for lo, hi in
             ((50, 150), (150, 500), (500, 2000), (2000, 6000), (6000, 16000))]
    t30, r30 = decay(pair, -35.0)
    t20, r20 = decay(pair, -25.0)
    print(f"\n[{name}] frames={len(x)} ch={x.shape[1]}")
    print(f"  K-loudness indep={loudness(x):+.3f} mono={loudness(x, True):+.3f} appAutoGain={app_auto_gain_db(x):+.3f}")
    print(f"  phantom L-R dB: 150-6k={pink_db(el,150,6000)-pink_db(er,150,6000):+.2f} "
          f"1-4k={pink_db(el,1000,4000)-pink_db(er,1000,4000):+.2f} 20-20k={pink_db(el,20,20000)-pink_db(er,20,20000):+.2f}")
    print(f"  early/late80 pair={early_late(pair):.2f} phantom={early_late(phantom):.2f}")
    print(f"  T30={t30:.3f}(r2 {r30:.3f}) T20={t20:.3f}(r2 {r20:.3f})")
    print("  bands dB 50-150..6-16k: " + " ".join(f"{val:+.2f}" for val in bands))
    print(f"  peak all={20*np.log10(np.abs(v).max()):+.2f} dBFS pair={20*np.log10(np.abs(v[:, PAIR]).max()):+.2f}")


def main():
    if OUT.exists() and any(OUT.glob("*.wav")):
        raise SystemExit(f"Outputs already exist in {OUT}; not overwriting.")
    built = {cfg: build(cfg) for cfg in ("C1", "C2")}
    _, installed = prod.read_wav_f32(INSTALLED)

    if installed.shape == built["C2"].shape:
        diff = built["C2"].astype(np.float64) - installed
        rms = np.sqrt(np.mean(diff ** 2) / np.mean(installed.astype(np.float64) ** 2))
        print(f"C2 (before matching) vs installed: identical={np.array_equal(built['C2'], installed)} "
              f"max|diff|={np.abs(diff).max():.3g} residual={20*np.log10(rms + 1e-30):.1f} dB")
    else:
        raise SystemExit(f"Shape mismatch: {built['C2'].shape} vs {installed.shape}")
    if 20 * np.log10(rms + 1e-30) > -90.0:
        raise SystemExit("C2 does not reproduce the installed file; stopping.")

    levels = {cfg: loudness(x) for cfg, x in built.items()}
    target = min(levels.values())
    OUT.mkdir(parents=True, exist_ok=True)
    for cfg, x in built.items():
        gain = target - levels[cfg]
        y = x if gain == 0 else (x * np.float32(10 ** (gain / 20.0))).astype(np.float32)
        path = OUT / f"Hall - WDR {cfg}.wav"
        prod.write_wav_f32(path, SR, y)
        print(f"\n{path.name}: matching gain {gain:+.3f} dB")
        m = prod.measure_metrics(path)
        print("  production checks: " + " ".join(f"{k}={m[k]:.2f}" for k in
              ("pre_peak_db", "ipsi_db", "ctr_db", "itd_diff", "auto_res", "tail_drift", "nan_count")))
        report(path.name, prod.read_wav_f32(path)[1])
    report("installed", installed)


if __name__ == "__main__":
    main()
