# AudioStage BRIR 预设技术档案与 DSP 制作规范（v3.3.3 原始基线档案）

> **版本演进说明（v3.7.0 / v1.2-final）**：本文档完整保留 `v3.3.3` 首批 5 套 BRIR 的原始声学设计、最小相位 DF-EQ 构造与声道映射契约（HeSuVi 14ch / Atmos 22ch）。自 **`v3.7.0`** 起，AudioStage 已升级为 **Route B 两层解耦架构**（`ZL Equalizer 2` 负责 B&K 5128 耳机校准），正式 BRIR 预设已扩充至 **9 套**（新增 `Studio - Salford`、`Cinema - ASH Wide` 与 `800 ms` 长度的 `Hall - WDR`，并将 `Room Tail` 升级至 `1.0 s` 档位）。最新 9 套生产 BRIR 验收表与构建规范请参阅 [声学校准与 BRIR 标准 (v1.2-final)](ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md)。
>
> **2026-12-30**：现为 12 间，另有 3 间计算生成的 Ideal 房间。LFE 不再是固定音量，改为按房间校准，见[同一标准 §3.1](ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md#31-虚拟房间lfe-与加载后验收v3120)。以下为历史档案。

---

## 一、系统上下文与硬件链路前提

- **宿主应用**：**AudioStage v3.3.3**（macOS 实时双耳空间音频卷积宿主，内置卷积与上混 DSP，**自身不做任何 EQ 染色**）。
- **目标听音硬件**：**AIAIAI TMA-2 Studio**（`S05 MKII` 生物纤维单元 + `E08` Alcantara 耳罩）。
- **后级校准插件**：卷积链路之后串联 **`AIAIAI: TMA-2 EQ Machine`**（Audio Unit）。
- **核心声学设计前提**：
  1. `TMA-2 + EQ Machine` 已完成面向耳道 / 目标曲线（近似漫射场 / Harman 方向）的耳机均衡。若直接接入含人头麦耳道耦合峰谷、或额外叠加低频目标曲线（如 `ASH Room Target Curve` 在 50–100 Hz 额外抬升 `+4 ~ +6.3 dB`）的原始 BRIR，就会发生**二次染色、低频双重棚架（鼓点松散发闷）或高频刺耳**。
  2. 因此，5 份预设全部采用 **“全方向功率谱均值驱动的单一公共最小相位 DF-EQ 逆滤波器”**，在保留各扬声器真实方向特性（ITD / ILD / 耳廓廓形陷波 / 房间早期反射空间感）的同时，将全方向漫射场平均频响（Diffuse-Field Average）拉平至中性 `0 dB` 基准，使 BRIR 与后级 `TMA-2 EQ Machine` 无缝衔接。

---

## 二、5 份成品预设总览

输出目录：`/Users/elephant/Library/Application Support/AudioStage/BRIRs/`  
统一编码格式：**`48,000 Hz / 32-bit IEEE Float WAV`**（含标准 `fmt (tag=3, 18B)` + `fact` + `data` chunk，interleaved，文件头偏移 `58 bytes`）。

| # | 文件名 | 原始数据集与房间 | 原始规格 | 成品声道格式 | 成品时长 / 帧数 | 文件大小 | 定位与适用场景 |
| :-: | :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| 1 | `Music - Dry Reference.wav` | **SADIE-II `D1_KU100`** 消声室 HRIR | 48 kHz / 24-bit<br>256 smp (`5.3 ms`) | **22 ch** (`7.1.4`) | **`32.0 ms`**<br>(`1,536 frames`) | `132 KB` | **纯干声近场监听 / 鼓点瞬态标杆**（零混响、零染色） |
| 2 | `Music - Calypso Studio.wav` | **ASH-Listening-Set `R01`**<br>Room Calypso (TU Berlin, `C1` KEMAR 45BA, 2.5m, RT60=0.306s) | 44.1 kHz / 24-bit<br>22,050 smp (`500 ms`) | **14 ch** (`7.1` HeSuVi) | **`500.0 ms`**<br>(`24,000 frames`) | `1.3 MB` | **音乐主力 · 紧致听音室**（高 DRR、极低低频起伏、流行/电子/人声全能） |
| 3 | `Music - WDR Control Room.wav` | **ASH-Listening-Set `R03`**<br>Control Room 7 (WDR Studios, `C1` KU100, 3.0m, RT60=0.266s) | 44.1 kHz / 24-bit<br>22,050 smp (`500 ms`) | **14 ch** (`7.1` HeSuVi) | **`500.0 ms`**<br>(`24,000 frames`) | `1.3 MB` | **音乐进阶 · 德国广播控制室**（略多自然空间呼吸感，古典/交响/爵士） |
| 4 | `Atmos - BBC Reference Studio.wav` | **BBC-RD-BRIRs**<br>BBC R&D Listening Room (ITU-R BS.1116, Genelec 8030A + KU100) | 48 kHz / Float32<br>16,384 smp (`341.3 ms`) | **22 ch** (`7.1.4`) | **`336.0 ms`**<br>(`16,128 frames`) | `1.4 MB` | **Atmos 7.1.4 音乐主力**（真物理 3D 测量标杆，声场通透干练） |
| 5 | `Atmos - ASH Cinema Room.wav` | **ASH-Listening-Set `R32`**<br>ASH Listening Room (`C1` KU100, 2.5m, RT60=0.35s, 3D 测量) | 44.1 kHz / 24-bit<br>22,050 smp (`500 ms`) | **22 ch** (`7.1.4`) | **`500.0 ms`**<br>(`24,000 frames`) | `2.0 MB` | **Atmos 7.1.4 / 电影观影主力**（实测 `E45` 天空 + 极平直扎实低频） |

> [!NOTE]
> **关于被淘汰素材的说明**：
> - `ASH R02 (WDR CR1)` 与 `ASH R35 (Studio C)`：实测对侧耳（`FL→R`）存在早反射峰值晚于直达声 `>10 ms` 且幅度反超的问题，已淘汰。
> - `SADIE-II D1/D2 Room BRIR`：缺 `±30°` 前置点位，且 50–200 Hz 低频驻波起伏高达 `18.5–19.7 dB`（`D2 KEMAR` 另有 6 kHz `+8.2 dB` 尖峰），仅保留了指标近乎完美的 `SADIE-II D1` 消声室 HRIR。

---

## 三、完整 DSP 制作管线（6 步确定性算法）

制作脚本归档于：[build_and_verify_brirs.swift](file:///Users/elephant/.gemini/antigravity/brain/b6af4461-5798-4d64-b36d-e7d3226b82d7/scratch/build_and_verify_brirs.swift)（Swift 6 + `Accelerate/vDSP` 双精度 FFT 与 `AVFAudio` 高精度重采样）。

```mermaid
flowchart LR
    S1["1. 全方向能量均值谱<br/>(24 / 32 / 96 / 236 方向)"] --> S2["2. 公共最小相位 DF-EQ<br/>(分数倍频程平滑 + Real Cepstrum)"]
    S2 --> S3["3. 全通道线性卷积<br/>(线性全长, 零时间截断)"]
    S3 --> S4["4. 44.1→48 kHz 重采样<br/>(AVAudioConverter .max + 积分增益)"]
    S4 --> S5["5. 前导静音裁剪 & 截窗淡出<br/>(1.00 ms 首峰 + 12 ms 半余弦淡出)"]
    S5 --> S6["6. 全局单标量响度对齐<br/>(Front FL+FR 150Hz–6kHz 1/f = 0.0 dB)"]
```

### Step 1 & 2：单一公共最小相位 DF-EQ 构造（核心声学逻辑）

1. **全方向功率谱均值（保留空间线索的关键）**：
   读取该数据集下**所有可用实测方向**（不仅限于最终入选的 7/11 只音箱），在双精度 FFT（`N_FFT ≥ 16384`，2的幂）下计算左右耳平均功率谱：
   $$P_{\mathrm{DF}}(k) = \frac{1}{M} \sum_{m=1}^{M} \frac{|H_{m,L}(k)|^2 + |H_{m,R}(k)|^2}{2}$$
   各预设参与均值的方向数 $M$：
   - `Music - Dry Reference`：**96 方向**（`ele ∈ {-30°, 0°, +30°, +45°}` × `az = 0°..345°` 步进 `15°`）
   - `Music - Calypso Studio`：**24 方向**（`R01 C1` 水平全周 `E0` 文件）
   - `Music - WDR Control Room`：**24 方向**（`R03 C1` 水平全周 `E0` 文件）
   - `Atmos - BBC Reference Studio`：**32 方向**（ITU-R BS.2051 全 3D 阵列全部 `BBCRD_LR_*.wav`）
   - `Atmos - ASH Cinema Room`：**236 方向**（`R32 C1` 全 `E-60..E60` 3D 文件）

2. **分数倍频程平滑（避免局部耳廓陷波过拟合）**：
   对 $P_{\mathrm{DF}}(k)$ 做等对数带宽滑动均值（SADIE 消声室用 **`1/6 octave`**；其余 4 个真实/虚拟房间用 **`1/3 octave`**）。

3. **目标增益与保护限幅**：
   - 参考基准功率 $P_{\mathrm{ref}}$：取平滑谱在 **`150 Hz – 6,000 Hz`** 内按粉噪 **`1/f`** 加权的均值（与 AudioStage 宿主 AutoLevel 完全一致）。
   - 逆滤波幅度：$G(f) = \sqrt{P_{\mathrm{ref}} / P_{\mathrm{smooth}}(f)}$。
   - **高低频边界过渡**：`< 30 Hz` 线性渐变衰减至 `0 dB`（至 18 Hz 归零）、`> 16.5 kHz` 渐变至 `0 dB`（至 20.5 kHz 归零），防止次声或极高频噪声放大。
   - **最大提升限幅**：房间 preset 上限 **`+9 dB`**（BBC 为 **`+10 dB`**，SADIE D1 为 **`+10 dB`**），最大衰减 **`-18 dB`**。

4. **Real Cepstrum 最小相位化（零 Pre-ringing）**：
   将对数幅度谱 $\ln G(k)$ 做 `IRFFT` 得到实倒谱 $c[n]$，乘最小相位窗（$c[0], c[N/2]$ 保持 `1×`，$1 \dots N/2-1$ 乘 `2×`，其余清零），再做 `FFT -> exp -> IRFFT` 提取截断 FIR 核（房间 BRIR 取 **`2048 taps`**，Dry Reference 取 **`1024 taps`**，末端 `1/8` 长度做余弦渐隐窗）。
   - **为什么不用线性相位 EQ？** 最小相位滤波器只产生因果延迟，**绝不产生冲击前的预振铃（pre-ringing）**，从而保住鼓点敲击前沿的瞬态锐度。
   - **为什么必须全通道用同一组 `dfFIR`？** 如果逐音箱或逐耳分别拉平，会抹掉水平/仰角变化的耳廓过滤波特征（pinna cues）和 ILD，导致前后不分、头中效应回归。

### Step 3 & 4：全长线性卷积与高精度重采样

- **线性卷积**：`linearConvolveFull(x, dfFIR)`（`FFT` 尺寸取 `nextPow2(len(x) + len(dfFIR) - 1)`，保留完整卷积尾音不被循环截断）。
- **重采样（44.1 kHz → 48 kHz）**：针对 ASH 源（`R01 / R03 / R32`），完全复刻 AudioStage `BRIRLibrary.swift` 的重采样逻辑——使用 `AVAudioConverter` 配合 `AVAudioQuality.max`，并乘以精确**脉冲积分增益系数** `inRate / outRate = 44100.0 / 48000.0 = 0.91875`，保证卷积后的单位脉冲通带能量（dB）与 48 kHz 原生信号 100% 等价。

### Step 5：共有前导静音裁剪、对齐与平滑截窗

- 计算前置主扬声器直达声主峰平均位置：`avgFrontPeak = (peakIndex(FL→L) + peakIndex(FR→R)) / 2`。
- 对当前预设内的**全部 7 或 11 只音箱、共 14 或 22 个通道施加完全相同的整数偏移量 `shift`**：
  - 房间预设（`Calypso` / `WDR` / `BBC` / `ASH Cinema`）：将平均前峰对齐到 **`48 samples (1.00 ms)`**（实测 BBC 原文件峰在 `~5.9 ms`，ASH 在 `~1.1–1.5 ms`，裁剪后均紧贴 `1.00 ms` 处，极低延迟且与宿主 LFE 逐采样自动对齐完全同步）。
  - 纯干声（`Dry Reference`）：原始 SADIE D1 为 `2.00 ms` 居中脉冲，前峰保留在 **`96 samples (2.00 ms)`**，防止前脉冲肩部被裁导致低频滚降。
  - **绝对保持各声道相对 ITD**：由于所有通道使用同一个 `shift` 常量，左右耳时间差与远近声程差零破坏。
- **平滑截窗与末端淡出**：
  - 4 份房间预设按完整长度（ASH `500.0 ms = 24,000 frames`，BBC `336.0 ms = 16,128 frames`）截取，并在末端 **`12 ms`（`576 frames`）** 施加半余弦淡出 $w[i] = \frac{1}{2}(1 + \cos(\pi i / L))$。
  - `Dry Reference` 截取 `32.0 ms`（`1,536 frames`），末端 `4 ms` 半余弦淡出。

### Step 6：全局统一标量响度基准

- 严格调用与 AudioStage `BRIRLibrary.computeFrontBroadbandAutoLevelGain` 数学完全一致的算法：计算前置 `FL + FR` 双耳不相关粉噪（`1/f` 加权，`150 Hz – 6 kHz`）平均宽带功率，求单一标量 $g = 1 / \sqrt{P_{\mathrm{front}}}$ 同步乘到所有 14/22 通道。
- **结果**：无论是开启还是关闭 AudioStage 的 `BRIR Auto Level` 开关，这 5 份 BRIR 的**残差增益都是 `0.000 dB`**，切换预设零音量跳变，且 100% 保持原汁原味的通道电平比例与 ILD。

---

## 四、各预设扬声器角度与声道序契约

AudioStage `BRIRLibrary.swift` 支持 4ch / 7ch / 14ch / 22ch，本次成品使用以下两种原生无损封装：

### A. `14 ch` 标准 HeSuVi `7.1` 封装
用于：`Music - Calypso Studio.wav`（`R01`）、`Music - WDR Control Room.wav`（`R03`）

| 通道索引 | 映射关系 | 源文件方位 (ASH 坐标系) | 通道索引 | 映射关系 | 源文件方位 (ASH 坐标系) |
| :---: | :--- | :--- | :---: | :--- | :--- |
| `ch 0` | `FL → L` | `E0_A-30` (左前 30°) | `ch 7` | `FR → R` | `E0_A30` (右前 30°) |
| `ch 1` | `FL → R` | `E0_A-30` | `ch 8` | `FR → L` | `E0_A30` |
| `ch 2` | `SL → L` | `E0_A-90` (左侧 90°) | `ch 9` | `SR → R` | `E0_A90` (右侧 90°) |
| `ch 3` | `SL → R` | `E0_A-90` | `ch 10` | `SR → L` | `E0_A90` |
| `ch 4` | `BL → L` | `E0_A-135` (左后 135°) | `ch 11` | `BR → R` | `E0_A135` (右后 135°) |
| `ch 5` | `BL → R` | `E0_A-135` | `ch 12` | `BR → L` | `E0_A135` |
| `ch 6` | `FC → L` | `E0_A0` (正中 0°) | `ch 13` | `FC → R` | `E0_A0` (正中 0°) |

*(注：HeSuVi 14ch 标准规定右侧声道先右耳后左耳，如 `7:FR→R, 8:FR→L`，AudioStage `remapToCanonical22` 会自动将其反交换还原为规范 `[→L, →R]` 对。)*

### B. `22 ch` AudioStage 原生 `Atmos 7.1.4` 封装（不含 LFE）
用于：`Music - Dry Reference.wav`（`SADIE D1`）、`Atmos - BBC Reference Studio.wav`（`BBC R&D`）、`Atmos - ASH Cinema Room.wav`（`ASH R32`）  
固定按 11 只音箱 `[→L, →R]` 顺序成对排列（`ch 0..21`），**LFE 由宿主独立处理并自动对齐前峰**：

| 音箱 & 通道对 | `SADIE-II D1` 坐标 | `BBC R&D` 坐标 | `ASH R32` 坐标 |
| :--- | :--- | :--- | :--- |
| `L (ch 0, 1)` | `azi 30.0°, ele 0.0°` | `M+030` | `E0_A-30` |
| `R (ch 2, 3)` | `azi 330.0°, ele 0.0°` | `M-030` | `E0_A30` |
| `C (ch 4, 5)` | `azi 0.0°, ele 0.0°` | `M+000` | `E0_A0` |
| `Ls (ch 6, 7)` | `azi 90.0°, ele 0.0°` | `M+090` | `E0_A-90` |
| `Rs (ch 8, 9)` | `azi 270.0°, ele 0.0°` | `M-090` | `E0_A90` |
| `Rls (ch 10, 11)` | `azi 135.0°, ele 0.0°` | `M+135` | `E0_A-135` |
| `Rrs (ch 12, 13)` | `azi 225.0°, ele 0.0°` | `M-135` | `E0_A135` |
| `Vhl (ch 14, 15)` | `azi 45.0°, ele 45.0°` | `U+045` | `E45_A-45` |
| `Vhr (ch 16, 17)` | `azi 315.0°, ele 45.0°` | `U-045` | `E45_A45` |
| `Ltr (ch 18, 19)` | `azi 135.0°, ele 45.0°` | `U+135` | `E45_A-135` |
| `Rtr (ch 20, 21)` | `azi 225.0°, ele 45.0°` | `U-135` | `E45_A135` |

---

## 五、磁盘实测自动化验收数据（`AVAudioFile` 回读验证）

以下数据全部来自最终成品 `.wav` 写入磁盘后，通过 macOS `AVAudioFile`（与 AudioStage 完全相同的解码与通道映射路径）回读实测的结果：

### 1. 格式安全性、LFE 对齐与空间线索保真度

| 预设文件 | `maxAbs` / `NaN` | 首峰对齐 | AutoLevel 残差 | ITD 极性校验 (FL / FR / C / Ls / Rs, ms) | 线索误差 (ΔITD / ΔILD) |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `Music - Dry Reference.wav` | `0.5340` / `0` | `96 smp` (`2.00 ms`) | **`-0.000 dB`** | `+0.29 / -0.23 / -0.02 / +0.81 / -0.90` | **`+0.00 ms`** / **`-0.02 dB`** |
| `Music - Calypso Studio.wav` | `0.4195` / `0` | `48 smp` (`1.00 ms`) | **`+0.000 dB`** | `+0.19 / -0.23 / +0.00 / +0.50 / -0.79` | `-0.04 ms` / `+0.02 dB` |
| `Music - WDR Control Room.wav` | `0.4381` / `0` | `48 smp` (`1.00 ms`) | **`+0.000 dB`** | `+0.23 / -0.21 / -0.04 / +0.71 / -0.83` | **`+0.00 ms`** / `-0.09 dB` |
| `Atmos - BBC Reference Studio.wav` | `0.4511` / `0` | `48 smp` (`1.00 ms`) | **`+0.000 dB`** | `+0.25 / -0.21 / +0.00 / +0.83 / -0.88` | **`+0.00 ms`** / `-0.34 dB` |
| `Atmos - ASH Cinema Room.wav` | `0.3679` / `0` | `48 smp` (`1.00 ms`) | **`-0.000 dB`** | `+0.27 / -0.25 / -0.02 / +0.79 / -0.81` | `+0.04 ms` / `+0.24 dB` |

*(注：`ITD > 0` 表示声源偏左时左耳先到；`FL` 正、`FR` 负、`C ≈ 0`、`Ls` 更大正、`Rs` 更大负，说明 5 份文件的左右极性与 HeSuVi/22ch 声道映射均 100% 正确。)*

### 2. 直达混响比（DRR）与处理前后 1/3 倍频程频响（dB）

| 预设文件 | 宽带 DRR<br>`5ms / 20ms` | 分频段 DRR20<br>`低(50-250) / 中(250-2k) / 高(2k-12k)` | Mono 50–200Hz<br>低频起伏 | 曲线 | 50 | 100 | 200 | 500 | 1k | 2k | 4k | 6k | 8k | 12k |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `Music - Dry Reference.wav` | `+64.5 / +101.7` | **`+22.6 / +33.0 / +40.6`** | **`0.2 dB`** | `DF-Raw` | +0.2 | +0.1 | -0.1 | +0.1 | +0.1 | +0.1 | -0.1 | +0.5 | -0.1 | +0.0 |
| | | | | `DF-Post` | -0.0 | -0.1 | +0.1 | -0.1 | -0.2 | -0.7 | +0.5 | +0.7 | -1.7 | +1.7 |
| | | | | `Mono-Post` | -0.7 | -0.9 | -0.9 | -4.0 | -5.0 | -7.5 | +0.6 | -5.6 | -7.5 | -1.8 |
| `Music - Calypso Studio.wav` | `+12.2 / +21.1` | **`+4.4 / +14.1 / +24.1`** | **`0.5 dB`** | `DF-Raw` | +4.1 | +1.4 | -0.6 | -0.3 | -0.8 | +0.4 | +0.1 | -0.9 | -0.7 | +0.2 |
| | | | | `DF-Post` | -0.0 | +0.1 | -0.3 | +0.0 | -0.0 | +0.2 | -0.2 | -0.4 | +0.9 | +0.1 |
| | | | | `Mono-Post` | -0.6 | -0.1 | -0.2 | -1.5 | -3.1 | -5.6 | +0.3 | -5.7 | -4.2 | -2.4 |
| `Music - WDR Control Room.wav` | `+9.1 / +13.7` | **`+4.3 / +9.7 / +11.3`** | **`1.4 dB`** | `DF-Raw` | +1.1 | +1.2 | -1.9 | +1.9 | +0.5 | -0.7 | +0.8 | -2.7 | -3.2 | -2.0 |
| | | | | `DF-Post` | -0.1 | +0.0 | -0.3 | +0.2 | +0.1 | -0.2 | -0.2 | -0.1 | -0.1 | +0.4 |
| | | | | `Mono-Post` | -0.2 | -0.2 | -1.3 | -2.8 | -3.9 | -6.9 | +0.5 | -4.1 | -3.9 | -3.3 |
| `Atmos - BBC Reference Studio.wav` | `+12.5 / +17.1` | `+2.2 / +11.6 / +14.5` | `6.4 dB` | `DF-Raw` | +1.0 | -3.0 | -1.1 | +0.4 | +1.0 | -0.0 | -0.2 | -0.8 | -0.8 | -1.4 |
| | | | | `DF-Post` | -0.7 | -0.2 | +0.1 | -0.1 | +0.1 | -0.2 | +0.2 | +0.2 | -1.2 | +0.3 |
| | | | | `Mono-Post` | -1.7 | -3.8 | +0.6 | -3.7 | -4.4 | -7.0 | -0.9 | -3.6 | -7.8 | -2.8 |
| `Atmos - ASH Cinema Room.wav` | `+8.4 / +12.8` | **`+6.7 / +7.4 / +11.3`** | **`1.2 dB`** | `DF-Raw` | +3.6 | +1.9 | -0.2 | +0.2 | -0.1 | -0.0 | -0.2 | -2.5 | -1.1 | -3.5 |
| | | | | `DF-Post` | -0.4 | -0.4 | +0.0 | +0.4 | -0.1 | -0.6 | +0.2 | +0.1 | -1.0 | +0.9 |
| | | | | `Mono-Post` | -0.6 | -0.7 | -0.7 | -2.8 | -2.9 | -5.3 | -0.7 | -4.9 | -6.0 | -3.7 |

> [!TIP]
> **给协作 AI（Gemini）的解读提示**：
> 1. `Mono-Post` 在 `2 kHz` 附近的 `-5.3 ~ -7.5 dB` 凹陷并非 EQ 缺陷，而是 `±30°` 前置立体声音箱到单耳的真实物理跨耳串音（crosstalk comb filtering，`ITD ≈ 0.25 ms` 半波长在 `2 kHz` 相消），这正是头外声像脱出的物理来源。
> 2. 所有预设已将全长导出（ASH `500 ms`、BBC `336 ms`、Dry `32 ms`），运行期由 AudioStage 的 `Room Tail` 菜单实时平滑截尾（`Dry 45 ms / Tight 100 ms / Studio 220 ms / Full 500 ms`）。
