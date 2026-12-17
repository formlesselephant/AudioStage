# AudioStage v3.8.0 Upgrade Plan — Transparent Peak Limiter, Auto Clip Guard & Center Focus Calibration

> **Status**:
> - **Part 1 (Transparent Peak Limiter & Auto Clip Guard)**: Confirmed by user (Ready for implementation)
> - **Part 2 (Center Focus & Atmos 7.1.4 Center `0°` Calibration)**: Confirmed by user — apply globally to both Stereo (Center Focus) and Atmos 7.1.4 (Ready for implementation)
> - **Part 3 (Center Focus `5:3` Linear Matrix & Polarity Check)**: Confirmed by user & verified via 9-BRIR simulation (`-0.03 dB` mean loudness delta) (Ready for implementation)

## Part 1 — Transparent Peak Limiter, Auto Clip Guard & Loudness Match Hardening (Confirmed)

### 1.1 Background & Root Cause
- Current Stage 3 protection in `Sources/AudioStage/Audio/RealtimeRenderEngine.swift` (`softClipSample`) is a memoryless, unlinked per-channel `tanh` waveshaper with knee `-0.30 dBFS` (`0.966`, headroom `0.034`) and ceiling `0.0 dBFS` (`1.0`).
- Under high post-EQ `Output Gain` (e.g., `+10.5 dB` after `BRIR Auto Level` `-3.5 dB` and `ZL Equalizer 2` Preamp `-7.7 ~ -9.8 dB`), BRIR convolution + minimum-phase EQ crest-factor expansion (`+2.5 ~ +5.5 dB`) pushes pop transients to `+1.5 ~ +3.5 dBFS`, where `(ax - 0.966) / 0.034` saturates `tanh` into flat-top hard clipping with odd-harmonic distortion, L/R image shift, and `> 0 dBTP` DAC inter-sample peaks (ISP).
- `Match Dry Level` in `Sources/AudioStage/App/AppController.swift` currently samples for `2.0 s` with `-2.0 dBFS` peak ceiling, allowing verse-sampled gains to clip heavily once louder chorus transients arrive.

### 1.2 Confirmed Design Decisions
1. **Limiter Architecture — Option A (2.0 ms Lookahead Stereo-Linked Transparent Peak Limiter)**:
   - **Ceiling**: **`-1.0 dBFS`** (`0.8912509`) to preserve DAC reconstruction ISP headroom.
   - **Lookahead Delay**: `2.0 ms` (`96` samples @ `48 kHz`, scaled proportionally across `44.1–384 kHz`, pre-allocated ring buffer in `RealtimeRenderEngine`, zero heap allocations in RT path).
   - **Stereo Linking**: Shared peak detector `max(|L|, |R|)` so gain reduction is identical on L and R (zero stereo image shift).
   - **Attack / Release**:
     - Attack: exact `2.0 ms` lookahead linear/raised-cosine ramp so gain reaches target right as the transient exits the delay line (zero overshoot, zero harmonic clipping).
     - Adaptive Release: fast `50 ms` release for short transients, smoothly extending up to `180 ms` under sustained limiting to prevent audible pumping.
   - **Bit-Perfect Transparency**: When `max(|L|, |R|) <= ceiling` and gain reduction `== 1.0`, samples pass unaltered through the delay line with zero gain multiplication.
   - **Final Backstop**: Keep a stereo-linked safety clamp at `-0.1 dBFS` (`0.9885`) strictly for NaN/Inf or extreme multi-tens-of-dB input spikes; only backstop hits increment `Clip · N`.
2. **Auto Clip Guard (Dynamic Output Gain Trim)**:
   - **Trigger**: Enabled by default via menu toggle (`Auto Clip Guard`); active only when `Output Gain > 0.0 dB` and either limiter gain reduction exceeds `1.5 dB` or safety backstop triggers.
   - **Adaptive Step**: Steps `Output Gain` down toward `0.0 dB` by `clamp(floor_to_0.5(excessDB), 0.5, 2.0) dB` per event, with a `600 ms` cooldown window between steps to avoid stair-stepping.
   - **Floor**: Never trims below **`0.0 dB`**; any occasional transient at `0.0 dB` is handled transparently by the lookahead limiter without lowering baseline volume.
   - **Persistence & Threading**: RT thread reports peak GR / guard request via lock-free atomics; `MainActor` applies the stepped `Output Gain` update (triggering the existing `15 ms` clickless gain ramp) and persists the device profile.
3. **`Match Dry Level` Hardening**:
   - Extend measurement window from `2.0 s` to **`3.5 s`**.
   - Tighten peak safety headroom from `-2.0 dBFS` to **`-3.5 dBFS`**.
4. **Signal Monitor Telemetry Upgrade**:
   - Upgrade bottom-right indicator to 3 states:
     - `Clean` (no limiting, `clipCount == 0`)
     - `Limit · -X.X dB` (limiter actively reducing gain; displays live peak GR with short hold)
     - `Clip · N` (backstop overload counter, clickable to reset)
   - Update displayed pipeline latency in Signal Monitor to include the `2.0 ms` limiter lookahead when active (not bypassed).

### 1.3 Files to Update (Part 1)
- `Sources/AudioStage/Audio/RealtimeRenderEngine.swift` — pre-allocated 2 ms lookahead stereo-linked limiter, adaptive release, GR telemetry atomic, Auto Clip Guard trigger atomic.
- `Sources/AudioStage/Audio/AudioPipelineCoordinator.swift` — expose GR snapshot and Auto Clip Guard notification bridge.
- `Sources/AudioStage/App/AppController.swift` — `Auto Clip Guard` toggle & adaptive gain-trim handler, `Match Dry Level` (`3.5 s` / `-3.5 dBFS`), latency reporting.
- `Sources/AudioStage/Persistence/PreferencesStore.swift` — persist `isAutoClipGuardEnabled` (default `true`).
- `Sources/AudioStage/UI/StatusBarController.swift` — add `Auto Clip Guard` toggle under Output Gain / Audio controls.
- `Sources/AudioStage/UI/SignalMonitorWindowController.swift` — 3-state `Clean` / `Limit · -X.X dB` / `Clip · N` badge.
- `Tests/AudioStageTests/` — unit tests for lookahead limiter ceiling (`<= -1.0 dBFS`), zero-overshoot transient step, stereo linking symmetry, bit-perfect pass-through below ceiling, and Auto Clip Guard step/floor clamping.

## Part 2 — Center `0°` Symmetrization & Phase Alignment (Confirmed: Stereo + Atmos 7.1.4)

### 2.1 Measured Root Cause
Quantitative acoustic analysis of all 9 production BRIRs shows two compounding causes for the leftward vocal shift when `Center Focus` is enabled:
1. **Intrinsic `C` Speaker Measurement Asymmetry (`ITD ≠ 0`, `ILD ≠ 0`)**: Real dummy-head measurements of the `0°` Center speaker contain residual head-yaw / room-reflection offsets (e.g., `Cinema - ASH Hall` `C` ITD `-114.6 µs`, `Studio - Calypso` `-117.2 µs`, `Cinema - ASH Focus` `-52.1 µs`, `Studio - WDR` `-28.6 µs` — negative = Left ear arrives earlier).
2. **Coherent Comb-Filter Interference between `FL+FR` and `C`**: `MIMOConvolverEngine.renderStereo` feeds the exact same coherent `>200 Hz` `Mid` signal simultaneously to `FL/FR` (`0.718`) and `C` (`0.762`). When `C` has asymmetric L/R ITD and/or `0.5–7.0` sample direct-arrival offset relative to `FL/FR`, `C→L` sums constructively with `FL→L + FR→L` while `C→R` partially cancels `FL→R + FR→R` in `1–4 kHz` — amplifying a subtle `0.5 dB` raw offset into **`+4.42 dB` L-R ILD** (`ASH Hall`) and **`+1.82 dB` L-R ILD** (`Calypso`).

### 2.2 Confirmed Load-Time Calibration (Zero RT CPU Cost, Preserves Late Reverb)
- Applied globally in `BRIRLibrary.loadAndPrepare(...)` for both Stereo Music (`Center Focus`) and Atmos 7.1.4 (`C` dialogue channel), without modifying source `.wav` files on disk:
  1. **Direct-Sound `0°` Symmetrization (`0..10 ms` + `5 ms` cosine crossfade)**: Fractional-delay align `C→L` and `C→R` to `0 µs` ITD (`200–1500 Hz` cross-correlation), then smoothly blend `C→L` and `C→R` to their symmetric average over the direct sound (`0..10 ms`), leaving late room reflections (`> 15 ms`) 100% original stereo decorrelated.
  2. **`C`-to-`FL/FR` Direct-Arrival Phase Alignment**: Cross-correlate `C` against `(FL+FR)` in `200–1500 Hz` over the first `15 ms` and fractional-delay align `C` to arrive in-phase with `FL/FR`, eliminating coherent `1–4 kHz` comb-filter cancellations.

### 2.3 Files to Update (Part 2)
- `Sources/AudioStage/Audio/BRIRLibrary.swift` — add `calibrateCenterChannel(...)` inside `loadAndPrepare(...)` after resampling/trimming and before auto-level scaling.
- `Tests/AudioStageTests/` — unit tests verifying `|ITD_C| < 15 µs`, `|ILD_C_direct| < 0.05 dB`, late tail (`> 20 ms`) decorrelation preserved, and `C`-to-`FL/FR` phase alignment.

## Part 3 — Center Focus `5:3` Linear Matrix Upgrade & Polarity Verification (Confirmed)

### 3.1 Tuning Parameters (`MIMOConvolverEngine.swift`)
- Upgrade Stereo `Center Focus` `FL/FR : C` ratio from `4:3` (`targetFrontMidGain = 0.718`, `targetCenterGain = 0.539`) to **`5:3`** (**`targetFrontMidGain = 0.780`**, **`targetCenterGain = 0.468`**).
- Hard-panned `L=1, R=0` improvement:
  - `FL` increases from `0.859` to `0.890` (`+0.31 dB`).
  - Opposite-channel `FR` bleed drops from `-17.0 dB` (`-0.141`) to **`-19.2 dB`** (`-0.110`).
  - Center `C` bleed drops from `-8.4 dB` (`0.381`) to **`-9.6 dB`** (`0.331`).
- Polarity verification included in Part 2's `calibrateCenterChannel(...)` (`|xcorr|` peak sign check against `FL+FR` in `200–1500 Hz`) so any inverted third-party/Personal BRIR `C` channel is automatically flipped in-phase.

### 3.2 9-BRIR Simulation Verification Summary (`5:3` `0.780 / 0.468` + `C` Calibration)
- **Mean Mono Vocal Loudness Delta (`ON - OFF`, `250–6000 Hz` pink-weighted)**: **`-0.03 dB`** (range `-0.78 dB` to `+0.82 dB`; `Studio - BBC` improved from `-1.70 dB` to `-0.05 dB`).
- **Center Image Alignment (`1–4 kHz ILD` / `ITD`)**:
  - `Cinema - ASH Hall`: `+4.42 dB / -70.3 µs` → **`+0.42 dB / -15.6 µs`**
  - `Cinema - ASH Focus`: `+1.36 dB / -46.9 µs` → **`+0.11 dB / -26.0 µs`**
  - `Studio - Calypso`: `+1.82 dB / -72.9 µs` (`+2.64 dB` shift from OFF) → **`-1.20 dB / -20.8 µs`** (`-0.38 dB` shift from OFF)
  - `Studio - Salford`: `+1.12 dB / +18.2 µs` → **`-0.15 dB / 0.0 µs`**
  - `Reference - Dry`: `-4.31 dB` (comb-filter skew) → **`-0.96 dB`**, and Hard-Left stereo width ILD recovered from `+5.01 dB` to **`+8.39 dB`** (vs `OFF +8.85 dB`).

### 3.3 Files to Update (Part 3)
- `Sources/AudioStage/Audio/MIMOConvolverEngine.swift` — update `targetFrontMidGain = 0.780`, `targetCenterGain = 0.468` and comments.
- `Tests/AudioStageTests/` — update/add Center Focus matrix & loudness-neutrality unit tests.
