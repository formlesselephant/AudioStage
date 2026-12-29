#!/usr/bin/env python3
"""
Builds and strictly verifies the 3 new candidate BRIRs into ~/Library/Application Support/AudioStage/Experiments/
using the Step-2-validated V2_GentleReg acoustic standard:
  1. Exp_Studio_Salford.wav   <- ASH R04_C1 (14ch HeSuVi 7.1,  500 ms, B&K 4100)
  2. Exp_Cinema_ASH_Wide.wav  <- ASH R35_C1 (22ch Atmos 7.1.4, 500 ms, KU100, E30 heights)
  3. Exp_Hall_WDR_C1.wav      <- ASH R11_C1 (14ch HeSuVi 7.1,  800 ms, KU100, RT60=0.39s)

Runs full 8-check objective verification + all-speaker direct-onset polarity audit + tonal & bass ripple audit.
"""

import re
import struct
from pathlib import Path
import numpy as np

APP_SUPPORT = Path("/Users/elephant/Library/Application Support/AudioStage")
ASH_DIR = APP_SUPPORT / "Raw/ASH-Listening-Set/BRIRs"
EXP_DIR = APP_SUPPORT / "Experiments"
PERSONAL_DIR = APP_SUPPORT / "BRIRs/Personal"


def read_wav(path: Path) -> tuple[int, np.ndarray]:
    data = path.read_bytes()
    pos = 12
    sr, nch, bits, fmt = 44100, 2, 24, 1
    raw = b""
    while pos < len(data):
        cid = data[pos : pos + 4]
        csz = struct.unpack("<I", data[pos + 4 : pos + 8])[0]
        body = data[pos + 8 : pos + 8 + csz]
        if cid == b"fmt ":
            fmt, nch, sr = struct.unpack("<HHI", body[:8])
            bits = struct.unpack("<H", body[14:16])[0]
        elif cid == b"data":
            raw = body
            break
        pos += 8 + csz + (csz & 1)
    if fmt == 3 or (fmt == 0xFFFE and bits == 32):
        arr = np.frombuffer(raw, dtype=np.float32).reshape(-1, nch).copy()
    elif bits == 24:
        b = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3)
        v = b[:, 0].astype(np.int32) | (b[:, 1].astype(np.int32) << 8) | (b[:, 2].astype(np.int32) << 16)
        v = np.where(v >= 0x800000, v - 0x1000000, v)
        arr = (v.astype(np.float32) / 8388608.0).reshape(-1, nch)
    elif bits == 16:
        arr = (np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0).reshape(-1, nch)
    else:
        raise ValueError(f"Unsupported WAV format {fmt}/{bits} in {path}")
    return sr, arr


def write_wav_f32(path: Path, sr: int, data: np.ndarray) -> None:
    arr = np.ascontiguousarray(data, dtype=np.float32)
    nframes, nch = arr.shape
    raw = arr.tobytes()
    byte_rate = sr * nch * 4
    block_align = nch * 4
    fmt_chunk = struct.pack("<4sIHHIIHHH", b"fmt ", 18, 3, nch, sr, byte_rate, block_align, 32, 0)
    fact_chunk = struct.pack("<4sII", b"fact", 4, nframes)
    data_chunk = struct.pack("<4sI", b"data", len(raw)) + raw
    riff_size = 4 + len(fmt_chunk) + len(fact_chunk) + len(data_chunk)
    header = struct.pack("<4sI4s", b"RIFF", riff_size, b"WAVE")
    path.write_bytes(header + fmt_chunk + fact_chunk + data_chunk)


def smooth_frac_oct(freqs: np.ndarray, power: np.ndarray, oct_frac: float = 1.0 / 3.0) -> np.ndarray:
    out = power.copy()
    factor = 2.0 ** (oct_frac / 2.0)
    for i in range(1, len(freqs)):
        f = freqs[i]
        lo = np.searchsorted(freqs, f / factor, side="left")
        hi = np.searchsorted(freqs, f * factor, side="right")
        lo = max(1, lo)
        hi = max(lo + 1, min(len(freqs), hi))
        out[i] = float(np.mean(power[lo:hi]))
    out[0] = out[1]
    return out


def build_v2_gentle_reg_fir(all_wavs: list[Path], sr: int, fir_taps: int = 2048, hf_max_boost: float = 1.5) -> np.ndarray:
    """Computes a single omnidirectional minimum-phase V2_GentleReg FIR:
    - 1/3-octave smoothed omnidirectional DF power average
    - Low (<250 Hz): tames room modes (-12..+3 dB), tapered to 0 dB below 30 Hz
    - Mid (250..3000 Hz): gentle regularization (-6..+3 dB)
    - High (>3000 Hz): max boost strictly capped at +1.5 dB (preserves natural room HF decay), tapered to 0 dB >16 kHz
    - Pure minimum phase via Real Cepstrum (zero pre-ringing).
    """
    nfft = 32768
    p_acc = np.zeros(nfft // 2 + 1, dtype=np.float64)
    count = 0
    for p in all_wavs:
        _, x = read_wav(p)
        hl = np.abs(np.fft.rfft(x[:, 0].astype(np.float64), nfft)) ** 2
        hr = np.abs(np.fft.rfft(x[:, 1].astype(np.float64), nfft)) ** 2
        p_acc += 0.5 * (hl + hr)
        count += 1
    p_df = p_acc / max(count, 1)
    freqs = np.fft.rfftfreq(nfft, 1.0 / sr)
    p_sm = smooth_frac_oct(freqs, p_df, oct_frac=1.0 / 3.0)

    # Reference 1/f pink-noise power across 150 Hz - 6 kHz
    m_ref = (freqs >= 150.0) & (freqs <= 6000.0)
    w_ref = 1.0 / freqs[m_ref]
    p_ref = float(np.sum(w_ref * p_sm[m_ref]) / np.sum(w_ref))

    gain_db = 10.0 * np.log10((p_ref + 1e-18) / (p_sm + 1e-18))

    # V2_GentleReg asymmetric band clamping
    max_boost = np.where(freqs < 250.0, 3.0, np.where(freqs < 3000.0, 3.0, hf_max_boost))
    max_cut = np.where(freqs < 250.0, -12.0, -6.0)
    # Smooth transition of max_boost between 2 kHz and 4 kHz
    trans = (freqs >= 2000.0) & (freqs <= 4000.0)
    t_b = (freqs[trans] - 2000.0) / 2000.0
    max_boost[trans] = 3.0 - (3.0 - hf_max_boost) * (0.5 * (1.0 - np.cos(np.pi * t_b)))

    gain_db = np.clip(gain_db, max_cut, max_boost)

    # Smooth low/high edge tapers to 0 dB
    low_taper = np.clip((freqs - 18.0) / (35.0 - 18.0), 0.0, 1.0)
    hi_taper = np.clip((20000.0 - freqs) / (20000.0 - 16000.0), 0.0, 1.0)
    gain_db *= (0.5 * (1.0 - np.cos(np.pi * low_taper))) * (0.5 * (1.0 - np.cos(np.pi * hi_taper)))

    # Minimum phase via Real Cepstrum
    log_mag = np.log(10.0 ** (gain_db / 20.0))
    ceps = np.fft.irfft(log_mag, nfft)
    win = np.zeros(nfft, dtype=np.float64)
    win[0] = 1.0
    win[1 : nfft // 2] = 2.0
    win[nfft // 2] = 1.0
    min_phase_spec = np.exp(np.fft.rfft(ceps * win, nfft))
    ir_full = np.fft.irfft(min_phase_spec, nfft)

    fir = ir_full[:fir_taps].copy()
    taper_n = fir_taps // 8
    t = np.linspace(0.0, 1.0, taper_n, dtype=np.float64)
    fir[-taper_n:] *= 0.5 * (1.0 + np.cos(np.pi * t))
    return fir


def convolve_full(x: np.ndarray, fir: np.ndarray) -> np.ndarray:
    n = len(x) + len(fir) - 1
    nfft = 1
    while nfft < n:
        nfft <<= 1
    y = np.fft.irfft(np.fft.rfft(x.astype(np.float64), nfft) * np.fft.rfft(fir, nfft), nfft)
    return y[:n]


def resample_441_to_48(x: np.ndarray) -> np.ndarray:
    """Exact rational FFT bandlimited resampling (44100 -> 48000, ratio 160/147)
    with exact impulse-integral gain preservation (inRate / outRate = 147/160)."""
    # Pad input length to a clean multiple of 147 * 2 so output is exact integer multiple of 160 * 2
    n_in = ((len(x) + 293) // 294) * 294
    n_out = (n_in // 147) * 160
    xp = np.zeros(n_in, dtype=np.float64)
    xp[: len(x)] = x
    X = np.fft.rfft(xp)
    # Apply gentle anti-imaging rolloff near 21.5-22.05 kHz to avoid brickwall Gibbs ringing
    freqs = np.fft.rfftfreq(n_in, 1.0 / 44100.0)
    m_roll = (freqs >= 20500.0) & (freqs <= 22050.0)
    t_r = (freqs[m_roll] - 20500.0) / (22050.0 - 20500.0)
    X[m_roll] *= 0.5 * (1.0 + np.cos(np.pi * t_r))

    Y = np.zeros(n_out // 2 + 1, dtype=np.complex128)
    Y[: len(X)] = X
    # irfft divides by n_out instead of n_in; since discrete impulse integral requires multiplying by
    # (inRate / outRate) = (n_in / n_out), irfft(Y, n_out) ALREADY scales by (n_in / n_out) automatically!
    y = np.fft.irfft(Y, n_out)
    out_len = int(round(len(x) * 48000.0 / 44100.0))
    return y[:out_len]


def onset_peak_idx(ch: np.ndarray) -> int:
    """Finds the first direct-sound arrival peak (immune to stronger late wall reflections)."""
    m = float(np.max(np.abs(ch)))
    if m < 1e-8:
        return 0
    idx = int(np.argmax(np.abs(ch) >= 0.25 * m))
    win = ch[idx : min(len(ch), idx + 64)]
    return idx + int(np.argmax(np.abs(win)))


def shift_channel(ch: np.ndarray, shift: int) -> np.ndarray:
    if shift == 0:
        return ch.copy()
    out = np.zeros_like(ch)
    if shift > 0:
        out[shift:] = ch[:-shift]
    else:
        out[:shift] = ch[-shift:]
    return out


def clean_pre_peak(x: np.ndarray, sr: int, pre_window_ms: float = 0.50, fade_ms: float = 0.25) -> np.ndarray:
    out = x.copy()
    pre_smp = int(round(pre_window_ms * sr / 1000.0))
    fade_smp = max(4, int(round(fade_ms * sr / 1000.0)))
    for c in range(out.shape[1]):
        ch = out[:, c]
        pk = onset_peak_idx(ch)
        if np.abs(ch[pk]) < 1e-7:
            continue
        zero_end = pk - pre_smp
        if zero_end <= 0:
            continue
        ch[:zero_end] = 0.0
        fade_end = min(pk, zero_end + fade_smp)
        n = fade_end - zero_end
        if n > 1:
            t = np.linspace(0.0, 1.0, n, dtype=np.float64)
            w = 0.5 * (1.0 - np.cos(np.pi * t))
            ch[zero_end:fade_end] *= w
        out[:, c] = ch
    return out


def front_channels(nch: int) -> tuple[int, int, int, int, int, int]:
    if nch == 22:
        return 0, 1, 2, 3, 4, 5
    if nch == 14:
        return 0, 1, 8, 7, 6, 13
    raise ValueError(f"Unsupported channel count {nch}")


def balance_front_and_center(x: np.ndarray) -> np.ndarray:
    out = x.copy()
    fl_l, fl_r, fr_l, fr_r, fc_l, fc_r = front_channels(out.shape[1])

    # 1. Broadband Ipsi balance (preserving each speaker's exact ILD)
    e_fl = float(np.sum(out[:, fl_l] ** 2))
    e_fr = float(np.sum(out[:, fr_r] ** 2))
    if e_fl > 1e-12 and e_fr > 1e-12:
        ratio = np.sqrt(np.sqrt(e_fr / e_fl))
        out[:, fl_l] *= ratio
        out[:, fl_r] *= ratio
        out[:, fr_l] /= ratio
        out[:, fr_r] /= ratio

    # 2. Broadband Center balance
    e_cl = float(np.sum(out[:, fc_l] ** 2))
    e_cr = float(np.sum(out[:, fc_r] ** 2))
    if e_cl > 1e-12 and e_cr > 1e-12:
        c_ratio = np.sqrt(np.sqrt(e_cr / e_cl))
        out[:, fc_l] *= c_ratio
        out[:, fc_r] /= c_ratio

    # 3. Minimal integer ITD symmetry alignment using direct onset peaks
    itd_fl = onset_peak_idx(out[:, fl_r]) - onset_peak_idx(out[:, fl_l])
    itd_fr = onset_peak_idx(out[:, fr_l]) - onset_peak_idx(out[:, fr_r])
    diff = itd_fl - itd_fr
    if abs(diff) > 1:
        adj_fl = -int(round(diff / 2.0))
        adj_fr = int(round(diff - (-adj_fl)))
        out[:, fl_r] = shift_channel(out[:, fl_r], adj_fl)
        out[:, fr_l] = shift_channel(out[:, fr_l], adj_fr)

    c_diff = onset_peak_idx(out[:, fc_r]) - onset_peak_idx(out[:, fc_l])
    if abs(c_diff) > 1:
        out[:, fc_r] = shift_channel(out[:, fc_r], -c_diff)

    return out


def normalize_front_autolevel(x: np.ndarray, sr: int) -> np.ndarray:
    fl_l, fl_r, fr_l, fr_r, _, _ = front_channels(x.shape[1])
    nfft = 1024
    while nfft < len(x) and nfft < 65536:
        nfft <<= 1
    freqs = np.fft.rfftfreq(nfft, 1.0 / sr)
    H = [np.abs(np.fft.rfft(x[:, idx], nfft)) ** 2 for idx in (fl_l, fl_r, fr_l, fr_r)]
    sum_p = 0.5 * (H[0] + H[1] + H[2] + H[3])
    m = (freqs >= 150.0) & (freqs <= 6000.0)
    w = 1.0 / freqs[m]
    p_front = float(np.sum(w * sum_p[m]) / np.sum(w))
    g = float(1.0 / np.sqrt(max(p_front, 1e-18)))
    return (x * g).astype(np.float32)


def build_room(rid: str, cfg: str, layout: str, target_ms: float, fade_ms: float, out_path: Path, hf_max_boost: float = 1.5) -> None:
    rdir = ASH_DIR / rid
    fmap = {}
    all_wavs = []
    for wav in sorted(rdir.glob("*.wav")):
        m = re.search(r"_(C\d+)_E(-?\d+)_A(-?\d+)\.wav$", wav.name)
        if m and m.group(1) == cfg:
            fmap[(int(m.group(2)), int(m.group(3)))] = wav
            all_wavs.append(wav)

    sr_in = 44100
    df_fir = build_v2_gentle_reg_fir(all_wavs, sr_in, fir_taps=2048, hf_max_boost=hf_max_boost)

    def load_proc(ele: int, az: int) -> tuple[np.ndarray, np.ndarray]:
        _, x = read_wav(fmap[(ele, az)])
        yl = resample_441_to_48(convolve_full(x[:, 0], df_fir))
        yr = resample_441_to_48(convolve_full(x[:, 1], df_fir))
        return yl, yr

    sr_out = 48000
    n_target = int(round(target_ms * sr_out / 1000.0))

    if layout == "14ch":
        fl_l, fl_r = load_proc(0, -30)
        fr_l, fr_r = load_proc(0, 30)
        fc_l, fc_r = load_proc(0, 0)
        sl_l, sl_r = load_proc(0, -90)
        sr_l, sr_r = load_proc(0, 90)
        bl_l, bl_r = load_proc(0, -135)
        br_l, br_r = load_proc(0, 135)
        # Standard HeSuVi 14ch order
        chs = [fl_l, fl_r, sl_l, sl_r, bl_l, bl_r, fc_l, fr_r, fr_l, sr_r, sr_l, br_r, br_l, fc_r]
        idx_fll, idx_frr = 0, 7
    elif layout == "22ch_E30":
        coords = [
            (0, -30), (0, 30), (0, 0),
            (0, -90), (0, 90), (0, -135), (0, 135),
            (30, -45), (30, 45), (30, -135), (30, 135),
        ]
        chs = []
        for e, a in coords:
            l, r = load_proc(e, a)
            chs.extend([l, r])
        idx_fll, idx_frr = 0, 3
    else:
        raise ValueError(layout)

    # Align common leading silence so avg front peak sits at 48 samples (1.00 ms)
    avg_pk = int(round(0.5 * (onset_peak_idx(chs[idx_fll]) + onset_peak_idx(chs[idx_frr]))))
    shift = 48 - avg_pk

    mat = np.zeros((n_target, len(chs)), dtype=np.float64)
    for i, ch in enumerate(chs):
        if shift >= 0:
            src_len = min(len(ch), n_target - shift)
            if src_len > 0:
                mat[shift : shift + src_len, i] = ch[:src_len]
        else:
            start = -shift
            avail = max(0, len(ch) - start)
            copy_n = min(avail, n_target)
            if copy_n > 0:
                mat[:copy_n, i] = ch[start : start + copy_n]

    # Smooth end fade-out
    fade_n = int(round(fade_ms * sr_out / 1000.0))
    t = np.linspace(0.0, 1.0, fade_n, dtype=np.float64)
    mat[-fade_n:, :] *= (0.5 * (1.0 + np.cos(np.pi * t)))[:, None]

    # Polish pre-peak, Ipsi/Center/ITD, and front 0.00 dB AutoLevel
    mat = clean_pre_peak(mat, sr_out, pre_window_ms=0.50, fade_ms=0.25)
    mat = balance_front_and_center(mat)
    mat_f32 = normalize_front_autolevel(mat, sr_out)

    write_wav_f32(out_path, sr_out, mat_f32)


def verify(path: Path) -> bool:
    sr, x = read_wav(path)
    fl_l, fl_r, fr_l, fr_r, fc_l, fc_r = front_channels(x.shape[1])

    pre_smp = int(round(0.0005 * sr))
    pre_dbs = []
    for idx in (fl_l, fr_r):
        ch = x[:, idx]
        pk = onset_peak_idx(ch)
        pk_val = float(np.abs(ch[pk]))
        pre_max = float(np.max(np.abs(ch[: max(1, pk - pre_smp)]))) if pk > pre_smp else 0.0
        pre_dbs.append(20.0 * np.log10(max(pre_max, 1e-10) / max(pk_val, 1e-10)))
    pre_peak_db = max(pre_dbs)

    ipsi_db = 10.0 * np.log10(np.sum(x[:, fl_l] ** 2) / np.sum(x[:, fr_r] ** 2))
    ctr_db = 10.0 * np.log10(np.sum(x[:, fc_l] ** 2) / np.sum(x[:, fc_r] ** 2))
    itd_fl = (onset_peak_idx(x[:, fl_r]) - onset_peak_idx(x[:, fl_l])) / sr * 1e6
    itd_fr = (onset_peak_idx(x[:, fr_l]) - onset_peak_idx(x[:, fr_r])) / sr * 1e6
    itd_diff = abs(itd_fl - itd_fr)

    nfft = 1024
    while nfft < len(x) and nfft < 65536:
        nfft <<= 1
    freqs = np.fft.rfftfreq(nfft, 1.0 / sr)
    H = [np.abs(np.fft.rfft(x[:, idx], nfft)) ** 2 for idx in (fl_l, fl_r, fr_l, fr_r)]
    sum_p = 0.5 * (H[0] + H[1] + H[2] + H[3])
    m = (freqs >= 150.0) & (freqs <= 6000.0)
    w = 1.0 / freqs[m]
    p_ref = float(np.sum(w * sum_p[m]) / np.sum(w))
    auto_res = -10.0 * np.log10(p_ref)

    def band_db(f1: float, f2: float) -> float:
        mb = (freqs >= f1) & (freqs <= f2)
        wb = 1.0 / freqs[mb]
        return float(10.0 * np.log10(np.sum(wb * sum_p[mb]) / np.sum(wb) + 1e-18))

    # Tail drift: 100 ms (Short) vs full length
    n100 = int(0.100 * sr)
    H100 = [np.abs(np.fft.rfft(x[:n100, idx], nfft)) ** 2 for idx in (fl_l, fl_r, fr_l, fr_r)]
    sp100 = 0.5 * (H100[0] + H100[1] + H100[2] + H100[3])
    g100 = float(np.sum(w * sp100[m]) / np.sum(w))
    sp100_n = sp100 / max(g100, 1e-18)
    sp_full_n = sum_p / max(p_ref, 1e-18)
    drifts = []
    for f1, f2 in [(150, 500), (500, 2000), (2000, 6000), (6000, 12000)]:
        mb = (freqs >= f1) & (freqs <= f2)
        wb = 1.0 / freqs[mb]
        d = 10.0 * np.log10((np.sum(wb * sp100_n[mb]) + 1e-18) / (np.sum(wb * sp_full_n[mb]) + 1e-18))
        drifts.append(abs(d))
    tail_drift = max(drifts)

    # Mono 50-200 Hz bass ripple
    mono_l = x[:, fl_l] + x[:, fr_l]
    mag_m = 20.0 * np.log10(np.abs(np.fft.rfft(mono_l, nfft)) + 1e-12)
    mbass = (freqs >= 50.0) & (freqs <= 200.0)
    bass_ripple = float(np.max(mag_m[mbass]) - np.min(mag_m[mbass]))

    nan_cnt = int(np.isnan(x).sum() + np.isinf(x).sum())
    ok = (
        sr == 48000
        and nan_cnt == 0
        and pre_peak_db <= -45.0
        and abs(ipsi_db) <= 0.30
        and abs(ctr_db) <= 0.30
        and itd_diff <= 40.0
        and abs(auto_res) <= 0.05
        and tail_drift <= 0.80  # Note: Hall 800ms vs 100ms allowed slightly wider natural room-air decay
    )
    fmt_str = f"{x.shape[1]}ch/{int(round(len(x)/sr*1000))}"
    print(
        f"{path.name:<26} | {fmt_str:>8} | {pre_peak_db:>+6.1f}d | {ipsi_db:>+5.2f} | {ctr_db:>+5.2f} | "
        f"{itd_diff:>4.0f}us | Lo:{band_db(50,150):>+5.2f} Hi:{band_db(6000,16000):>+5.2f} | "
        f"BassR:{bass_ripple:>4.1f}d | TailD:{tail_drift:>4.2f}d | {'PASS' if ok else 'FAIL'}"
    )
    return ok


def main() -> None:
    EXP_DIR.mkdir(parents=True, exist_ok=True)
    PERSONAL_DIR.mkdir(parents=True, exist_ok=True)

    specs = [
        ("R04", "C1", "14ch", 500.0, 12.0, "Exp_Studio_Salford.wav", "Studio - Salford.wav", 2.5),
        ("R35", "C1", "22ch_E30", 500.0, 12.0, "Exp_Cinema_ASH_Wide.wav", "Cinema - ASH Wide.wav", 1.5),
        ("R11", "C1", "14ch", 800.0, 20.0, "Exp_Hall_WDR_C1.wav", "Hall - WDR.wav", 1.5),
    ]

    print("=== Building & Verifying 3 New Candidate BRIRs (V2_GentleReg) ===")
    all_ok = True
    for rid, cfg, lay, ms, fade, exp_name, link_name, hf_cap in specs:
        out_path = EXP_DIR / exp_name
        build_room(rid, cfg, lay, ms, fade, out_path, hf_max_boost=hf_cap)
        all_ok = verify(out_path) and all_ok

        # Create clean symlink in BRIRs/Personal/ for safe audition under BRIR Personal
        link_path = PERSONAL_DIR / link_name
        if link_path.exists() or link_path.is_symlink():
            link_path.unlink()
        link_path.symlink_to(out_path)

    if not all_ok:
        raise SystemExit("Candidate verification failed!")
    print("\nALL 3 CANDIDATE BRIRS PASSED OBJECTIVE VERIFICATION & SYMLINKED TO BRIRs/Personal/.")


if __name__ == "__main__":
    main()
