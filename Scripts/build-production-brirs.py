#!/usr/bin/env python3
"""
AudioStage Production BRIR Builder & 8-Check Objective Verifier (v1.2-final, 9 Presets).

Implements the cross-headphone validated Route B standard (Scheme A1 + T2):
1. Reads a supplied source tree (Backup_BRIRs_v3.3.3/ and Experiments/) without modifying it.
2. Produces 9 production 48 kHz / 32-bit Float WAV BRIRs ordered Reference -> Studio -> Cinema -> Hall:
   - Reference - Dry.wav     (22ch 7.1.4, 32 ms)  : SADIE-II D1_KU100, natural phase preserved, pre-ringing cleaned
   - Studio - Calypso.wav    (14ch HeSuVi, 500 ms): ASH R01 KEMAR 45BA, balanced Ipsi/Center/ITD, 0.00 dB aligned
   - Studio - BBC.wav        (22ch 7.1.4, 336 ms) : BBC R&D ITU-R BS.1116 KU100 (V2 GentleReg champion)
   - Studio - WDR.wav        (14ch HeSuVi, 500 ms): ASH R03 WDR Control Room 7 KU100, balanced Ipsi/Center/ITD
   - Studio - Salford.wav    (14ch HeSuVi, 500 ms): ASH R04_C1 Univ. of Salford Listening Room (B&K 4100)
   - Cinema - ASH Focus.wav  (22ch 7.1.4, 500 ms) : ASH R32 C1 KU100 focused/accurate
   - Cinema - ASH Hall.wav   (22ch 7.1.4, 500 ms) : ASH R32 C1 KU100 spacious hall (V2 GentleReg)
   - Cinema - ASH Wide.wav   (22ch 7.1.4, 500 ms) : ASH R35_C1 Studio C 4.0 m KU100 + E30 heights
   - Hall - WDR.wav          (14ch HeSuVi, 800 ms): ASH R11_C1 WDR Small Broadcast Studio (17.3x11.1x6.2 m, KU100)
3. Runs all 8 objective acceptance checks on every written file from disk.
"""

import argparse
import struct
from pathlib import Path
import numpy as np


def read_wav_f32(path: Path) -> tuple[int, np.ndarray]:
    data = path.read_bytes()
    pos = 12
    sr, nch, bits, fmt = 48000, 1, 32, 3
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
    else:
        raise ValueError(f"Unsupported WAV format {fmt}/{bits} in {path}")
    return sr, arr


def write_wav_f32(path: Path, sr: int, data: np.ndarray) -> None:
    arr = np.ascontiguousarray(data, dtype=np.float32)
    nframes, nch = arr.shape
    raw = arr.tobytes()
    byte_rate = sr * nch * 4
    block_align = nch * 4
    fmt_chunk = struct.pack(
        "<4sIHHIIHHH",
        b"fmt ",
        18,
        3,  # IEEE Float
        nch,
        sr,
        byte_rate,
        block_align,
        32,
        0,
    )
    fact_chunk = struct.pack("<4sII", b"fact", 4, nframes)
    data_chunk = struct.pack("<4sI", b"data", len(raw)) + raw
    riff_size = 4 + len(fmt_chunk) + len(fact_chunk) + len(data_chunk)
    header = struct.pack("<4sI4s", b"RIFF", riff_size, b"WAVE")
    with path.open('xb') as output:
        output.write(header + fmt_chunk + fact_chunk + data_chunk)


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
    """Zeros spurious pre-ringing energy earlier than (peak - pre_window_ms) per channel
    with a smooth half-cosine fade-in after (peak - pre_window_ms), preserving the main
    impulse body and post-onset acoustic phase."""
    out = x.copy()
    pre_smp = int(round(pre_window_ms * sr / 1000.0))
    fade_smp = max(4, int(round(fade_ms * sr / 1000.0)))
    for c in range(out.shape[1]):
        ch = out[:, c]
        pk = int(np.argmax(np.abs(ch)))
        if np.abs(ch[pk]) < 1e-7:
            continue
        zero_end = pk - pre_smp
        if zero_end <= 0:
            continue
        ch[:zero_end] = 0.0
        fade_end = min(pk, zero_end + fade_smp)
        n = fade_end - zero_end
        if n > 1:
            t = np.linspace(0.0, 1.0, n, dtype=np.float32)
            w = 0.5 * (1.0 - np.cos(np.pi * t))
            ch[zero_end:fade_end] *= w
        out[:, c] = ch
    return out


def front_channels(x: np.ndarray) -> tuple[int, int, int, int, int, int]:
    """Returns indices (fl_l, fl_r, fr_l, fr_r, fc_l, fc_r) for 22ch or 14ch HeSuVi."""
    if x.shape[1] == 22:
        return 0, 1, 2, 3, 4, 5
    elif x.shape[1] == 14:
        return 0, 1, 8, 7, 6, 13
    raise ValueError(f"Unsupported channel count {x.shape[1]}")


def balance_front_and_center(x: np.ndarray, sr: int, align_itd: bool = True) -> np.ndarray:
    """Applies broadband scalar Ipsi & Center balance (0.00 dB) and optional minimal ITD symmetry
    adjustment (<=2 smp) while preserving natural binaural phase."""
    out = x.copy()
    fl_l, fl_r, fr_l, fr_r, fc_l, fc_r = front_channels(out)

    # 1. Broadband Ipsi balance (FL vs FR pair, preserving each speaker's exact ILD)
    e_fl = float(np.sum(out[:, fl_l] ** 2))
    e_fr = float(np.sum(out[:, fr_r] ** 2))
    if e_fl > 1e-12 and e_fr > 1e-12:
        ratio = np.sqrt(np.sqrt(e_fr / e_fl))
        out[:, fl_l] *= ratio
        out[:, fl_r] *= ratio
        out[:, fr_l] /= ratio
        out[:, fr_r] /= ratio

    # 2. Broadband Center balance (FC->L vs FC->R)
    e_cl = float(np.sum(out[:, fc_l] ** 2))
    e_cr = float(np.sum(out[:, fc_r] ** 2))
    if e_cl > 1e-12 and e_cr > 1e-12:
        c_ratio = np.sqrt(np.sqrt(e_cr / e_cl))
        out[:, fc_l] *= c_ratio
        out[:, fc_r] /= c_ratio

    # 3. Minimal integer ITD symmetry alignment if |ITD_FL - ITD_FR| > 1 sample (~21 us)
    if align_itd:
        pk_fll = int(np.argmax(np.abs(out[:, fl_l])))
        pk_flr = int(np.argmax(np.abs(out[:, fl_r])))
        pk_frr = int(np.argmax(np.abs(out[:, fr_r])))
        pk_frl = int(np.argmax(np.abs(out[:, fr_l])))
        itd_fl = pk_flr - pk_fll
        itd_fr = pk_frl - pk_frr
        diff = itd_fl - itd_fr
        if abs(diff) > 1:
            adj_fl = -int(round(diff / 2.0))
            adj_fr = int(round(diff - (-adj_fl)))
            out[:, fl_r] = shift_channel(out[:, fl_r], adj_fl)
            out[:, fr_l] = shift_channel(out[:, fr_l], adj_fr)

        pk_cl = int(np.argmax(np.abs(out[:, fc_l])))
        pk_cr = int(np.argmax(np.abs(out[:, fc_r])))
        c_diff = pk_cr - pk_cl
        if abs(c_diff) > 1:
            out[:, fc_r] = shift_channel(out[:, fc_r], -c_diff)

    return out


def normalize_front_autolevel(x: np.ndarray, sr: int) -> np.ndarray:
    """Normalizes global scalar gain so Front FL+FR 150 Hz–6 kHz 1/f pink-noise power == 1.0 (0.00 dB)."""
    fl_l, fl_r, fr_l, fr_r, _, _ = front_channels(x)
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


def measure_metrics(path: Path) -> dict:
    sr, x = read_wav_f32(path)
    fl_l, fl_r, fr_l, fr_r, fc_l, fc_r = front_channels(x)
    pre_smp = int(round(0.0005 * sr))
    pre_dbs = []
    for idx in (fl_l, fr_r):
        ch = x[:, idx]
        pk = int(np.argmax(np.abs(ch)))
        pk_val = float(np.abs(ch[pk]))
        pre_max = float(np.max(np.abs(ch[: max(1, pk - pre_smp)]))) if pk > pre_smp else 0.0
        pre_dbs.append(20.0 * np.log10(max(pre_max, 1e-10) / max(pk_val, 1e-10)))
    pre_peak_db = max(pre_dbs)

    ipsi_db = 10.0 * np.log10(np.sum(x[:, fl_l] ** 2) / np.sum(x[:, fr_r] ** 2))
    ctr_db = 10.0 * np.log10(np.sum(x[:, fc_l] ** 2) / np.sum(x[:, fc_r] ** 2))
    itd_fl = (int(np.argmax(np.abs(x[:, fl_r]))) - int(np.argmax(np.abs(x[:, fl_l])))) / sr * 1e6
    itd_fr = (int(np.argmax(np.abs(x[:, fr_l]))) - int(np.argmax(np.abs(x[:, fr_r])))) / sr * 1e6
    itd_diff = abs(itd_fl - itd_fr)

    nfft = 1024
    while nfft < len(x) and nfft < 65536:
        nfft <<= 1
    freqs = np.fft.rfftfreq(nfft, 1.0 / sr)
    H = [np.abs(np.fft.rfft(x[:, idx], nfft)) ** 2 for idx in (fl_l, fl_r, fr_l, fr_r)]
    sum_p = 0.5 * (H[0] + H[1] + H[2] + H[3])
    m = (freqs >= 150.0) & (freqs <= 6000.0)
    w = 1.0 / freqs[m]
    auto_res = -10.0 * np.log10(float(np.sum(w * sum_p[m]) / np.sum(w)))

    def band_db(f1: float, f2: float) -> float:
        mb = (freqs >= f1) & (freqs <= f2)
        wb = 1.0 / freqs[mb]
        return float(10.0 * np.log10(np.sum(wb * sum_p[mb]) / np.sum(wb) + 1e-18))

    tail_drift = 0.0
    if len(x) > int(0.10 * sr):
        n90 = int(0.090 * sr)
        H90 = [np.abs(np.fft.rfft(x[:n90, idx], nfft)) ** 2 for idx in (fl_l, fl_r, fr_l, fr_r)]
        sp90 = 0.5 * (H90[0] + H90[1] + H90[2] + H90[3])
        g90 = float(np.sum(w * sp90[m]) / np.sum(w))
        sp90_n = sp90 / max(g90, 1e-18)
        sp_full_n = sum_p / max(float(np.sum(w * sum_p[m]) / np.sum(w)), 1e-18)
        drifts = []
        for f1, f2 in [(150, 500), (500, 2000), (2000, 6000), (6000, 12000)]:
            mb = (freqs >= f1) & (freqs <= f2)
            wb = 1.0 / freqs[mb]
            d = 10.0 * np.log10((np.sum(wb * sp90_n[mb]) + 1e-18) / (np.sum(wb * sp_full_n[mb]) + 1e-18))
            drifts.append(abs(d))
        tail_drift = max(drifts)

    return {
        "sr": sr,
        "ch": x.shape[1],
        "ms": len(x) / sr * 1000.0,
        "pre_peak_db": pre_peak_db,
        "ipsi_db": ipsi_db,
        "ctr_db": ctr_db,
        "itd_fl": itd_fl,
        "itd_fr": itd_fr,
        "itd_diff": itd_diff,
        "auto_res": auto_res,
        "hf_6_16k": band_db(6000, 16000),
        "tail_drift": tail_drift,
        "nan_count": int(np.isnan(x).sum() + np.isinf(x).sum()),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description='Build into a new staging directory only; never install or clean inputs.')
    parser.add_argument('--source', type=Path, required=True, help='Read-only root containing Backup_BRIRs_v3.3.3 and Experiments')
    parser.add_argument('--staging', type=Path, required=True, help='New directory outside source and live AudioStage data')
    args = parser.parse_args()
    source = args.source.resolve(strict=True)
    BACKUP_DIR = (source / 'Backup_BRIRs_v3.3.3').resolve(strict=True)
    EXP_DIR = (source / 'Experiments').resolve(strict=True)
    live = (Path.home() / 'Library/Application Support/AudioStage').resolve()
    staging = args.staging.resolve()
    if args.staging.is_symlink() or any(staging.is_relative_to(p) for p in (source, BACKUP_DIR, EXP_DIR, live)):
        parser.error('Staging must be separate from input and live data')

    builds = [
        ("Reference - Dry.wav", BACKUP_DIR / "Music - Dry Reference.wav", 0.50, 0.25),
        ("Studio - Calypso.wav", BACKUP_DIR / "Music - Calypso Studio.wav", 0.50, 0.25),
        ("Studio - BBC.wav", EXP_DIR / "Exp_BBC_V2_GentleReg.wav", 0.50, 0.25),
        ("Studio - WDR.wav", BACKUP_DIR / "Music - WDR Control Room.wav", 0.50, 0.25),
        ("Studio - Salford.wav", EXP_DIR / "Exp_Studio_Salford.wav", 0.50, 0.25),
        ("Cinema - ASH Focus.wav", BACKUP_DIR / "Atmos - ASH Cinema Room.wav", 0.50, 0.25),
        ("Cinema - ASH Hall.wav", EXP_DIR / "Exp_ASH_Cinema_V2_GentleReg.wav", 0.50, 0.25),
        ("Cinema - ASH Wide.wav", EXP_DIR / "Exp_Cinema_ASH_Wide.wav", 0.50, 0.25),
        ("Hall - WDR.wav", EXP_DIR / "Exp_Hall_WDR_C1.wav", 0.50, 0.25),
    ]

    for _, path, _, _ in builds:
        if not path.is_file():
            parser.error(f'Missing source: {path}')
    staging.mkdir(mode=0o700, exist_ok=False)
    print(f"Staging only: {staging}")
    print("\n=== Building 9 Production BRIRs (v1.2-final) ===")
    all_passed = True
    print(f"{'Preset':<32} | {'Fmt':>7} | {'PrePk':>7} | {'Ipsi':>6} | {'Ctr':>6} | {'dITD':>6} | {'6k-16k':>6} | {'TailD':>5} | {'Pass'}")
    print("-" * 108)

    for out_name, src_path, pre_w, fade_w in builds:
        sr, x = read_wav_f32(src_path)
        y = clean_pre_peak(x, sr, pre_window_ms=pre_w, fade_ms=fade_w)
        y = balance_front_and_center(y, sr, align_itd=True)
        y = normalize_front_autolevel(y, sr)
        out_path = staging / out_name
        write_wav_f32(out_path, sr, y)

        m = measure_metrics(out_path)
        is_dry = "Dry" in out_name
        pre_ok = m["pre_peak_db"] <= (-60.0 if is_dry else -45.0)
        ok = (
            m["sr"] == 48000
            and m["nan_count"] == 0
            and pre_ok
            and abs(m["ipsi_db"]) <= 0.30
            and abs(m["ctr_db"]) <= 0.30
            and m["itd_diff"] <= 40.0
            and abs(m["auto_res"]) <= 0.05
            and m["tail_drift"] <= 0.50
        )
        all_passed = all_passed and ok
        fmt_str = f"{m['ch']}ch/{int(round(m['ms']))}"
        print(
            f"{out_name:<32} | {fmt_str:>7} | {m['pre_peak_db']:>+6.1f}d | "
            f"{m['ipsi_db']:>+5.2f} | {m['ctr_db']:>+5.2f} | {m['itd_diff']:>4.0f}us | "
            f"{m['hf_6_16k']:>+6.2f} | {m['tail_drift']:>4.2f}d | {'PASS' if ok else 'FAIL'}"
        )

    if not all_passed:
        raise SystemExit("One or more BRIR presets failed objective verification!")
    print("\nALL 9 PRODUCTION BRIRS PASSED ALL 8 OBJECTIVE CHECKS.")


if __name__ == "__main__":
    main()
