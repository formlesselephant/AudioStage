# AudioStage 两层耳机校准架构与 BRIR 声学标准

> **2026-12-30 更新**：现有 12 间房间，含 3 间计算生成的 Ideal；新增 LFE 校准和“应用加载后”验收，见 [§3.1](#31-虚拟房间lfe-与加载后验收v3120)。下文第 5 节是 2026-12-17 的历史验收表。  
> **文档状态**：`v1.2-final`（已完成 Step 1 耳机校准、Step 2 跨耳机单盲测试、全量 9 套正式 BRIR 构建与 8 项客观验收、3 分区 Engine 架构、`1.0 s` Room Tail 与 Signal Monitor Stereo 虚拟扬声器升级）  
> **适用版本**：AudioStage v3.7.0+  
> **最后更新**：2026-12-17

## 1. 核心架构：两层解耦模型（Route B）

为使任意耳机在 AudioStage 中都能输出平直、准确、跨设备一致的声音，同时保持 App 架构简洁（不增加个性化/低频补偿旋钮；需要个性化 HRTF 时直接替换 BRIR 文件），系统严格划分为**两层解耦架构**：

```mermaid
flowchart LR
    A["输入音频 (2.0 / 7.1.4)"] --> B["Layer 1: 通用 BRIR 卷积层 (空间定位 + 房间声学)"]
    B --> C["App 响度与尾音控制 (AutoLevel -3.5 dB + Room Tail)"]
    C --> D["Layer 2: 耳机终端校准 EQ (5128 DF + -0.8 dB/oct Tilt)"]
    D --> E["任意目标耳机"]
```

### 1.1 Layer 2：耳机终端校准标准与目标设备清单
- **统一目标曲线**：**`B&K 5128 DF + -0.8 dB/oct Tilt`**（以 `1 kHz` 为旋转轴，对应低频 `60 Hz ≈ +3.2 dB`、高频 `8 kHz ≈ -2.4 dB`，基准曲线采用 AutoEq / Headphones.com 官方 `Diffuse field 5128.csv`）。
- **后置 AU 宿主选型**：**`ZL Equalizer 2`**（macOS Apple Silicon 原生 AU，64-bit 浮点，最高 24 段，支持原生 JSON 预设导入）。
- **核心工程红线**：
  1. **最小相位与静态锁定**：`Filter Structure = Minimum Phase`（零延迟、无预振铃、禁用 `Parallel`），24 段 `Dynamic EQ = Off`，`Auto Gain (AGC) = Off`（避开 0 dB 硬削波器），`Order = 12 dB/oct`（标准二阶 RBJ 双二阶滤波器）。
  2. **防过拟合与高频克制**：20 Hz–6 kHz 采用 7–11 段低/中 Q 值精细贴合；`> 6 kHz` 仅允许宽带 `High Shelf`（`Q ∈ [0.65, 0.85]`），严禁追逐单一人头的耳道窄峰/窄谷（如 AirPods Max 4.8–5.0 kHz 窄带耦合谷）。
  3. **瞬态与采样间峰值（ISP）防削波余量**：`Preamp = -(peak_boost + 2.0 dB)`。将余量提升至 `2.0 dB` 后，可消除最小相位群延迟重排引发的绝大部分后置 EQ 削波。
  4. **独立校准测试方式**：在 AudioStage 中保持总 `Bypass` **关闭**、将 **`Layout` 设为 `Off`**（仅关闭 Layer 1 空间卷积，保留 Layer 2 后置 AU），并通过 ZL Equalizer 2 右上角电源图标切换 EQ 开/关。
- **目标校准设备矩阵（共 5 副耳机 / 6 种声学配置）**：
  1. **Apple AirPods Max（2 代 / USB-C，ANC 开）** — `5128_APM2_ANC.json`（✅ 实耳验收通过，主基准）
  2. **Apple AirPods Pro 2（2 代，ANC 开）** — `5128_APP2_ANC.json`（✅ 实耳验收通过，与 Max 2 音色一致）
  3. **AIAIAI TMA-2 Studio（`S05 MKII` + `E08` Alcantara 耳罩）** — `5128_TMA2_S05_E08_v2_Final.json`（✅ 实耳验收通过，跨耳机音色与声场高度一致）
  4. **AIAIAI TMA-2 Studio（`S05 MKII` + `E04` PU 皮耳罩）** — `5128_TMA2_S05_E04_v2_Final.json`（✅ 预设定版完成）
  5. **Sony WH-1000XM5（标准版，ANC 开）** — `5128_XM5_ANC.json`（已生成，待设备在手复核）
  6. **Apple AirPods 4（ANC 版，ANC 开）** — `5128_AP4_ANC.json`（已生成，待设备在手复核）

### 1.2 Layer 1：通用 BRIR 声学层标准
- **职责边界**：仅负责双耳空间定位（ITD / ILD / 耳廓频谱线索）与真实可控的房间声学反射。
- **四条红线**：
  1. **禁止内置耳机补偿**：BRIR 不得为特定耳机预设倾斜或低频增益。
  2. **禁止二次叠加 DF-EQ**：源数据集若已在源头完成扩散场均衡，**不得再次执行全长反滤波**，防止引入预振铃与高频波纹。
  3. **禁止全长拉平房间高频吸声**：真实房间中后期混响（`50–500 ms`）存在自然的空气与吸声材料高频衰减；若用全长 EQ 强行拉回 `0 dB`，会把衰减反向补偿到直达声（`0–5 ms`），导致直达声刺耳发紧。
  4. **保留 Dry 预设的自然双耳相位与微尾音**：实耳盲测证明，对消声室 HRIR 强行执行纯最小相位化与左右镜像会抹除 KU100 头部衍射自然过量相位，导致声场发窄、脱头感下降；Dry 预设应仅做 `-0.5 ms` 前置预振铃清理与宽带 Ipsi/Center/ITD 对称校正。
- **自制声场的例外已撤回**（2026-12-30）：曾允许在 2、4、8 kHz 补偿直达声。首轮试听齿音偏重，且补偿后总响应比 Dolby Atmos Music 监听曲线高约 1.5 dB，用户要求改用原始数据。自制声场与其他房间一样遵守上述红线，不加音色补偿。依据见[记录](../plans/post-v3.8.0/research/virtual-rooms-v2.md)。

## 2. Step 1 耳机校准方案与实测验证记录（2026-12-16）

### 2.1 数据源筛选与避坑总结
- **AirPods Max 2 (`5128_APM2_ANC.json`)**：采用 Earphones Archive B&K 5128（720 点 L/R 均值），并与 SoundGuys 2 代 USB-C 实测在 32–500 Hz 核验一致（偏差 ≤ 0.5 dB）；主动降权避开 4.3–5.8 kHz 窄带耦合抵消谷，防止 6 kHz 刺耳。
- **AirPods Pro 2 (`5128_APP2_ANC.json`)**：采用 Listener / Headphones.com B&K 5128（`APP2 75dB` L/R 均值，1054 点宽带噪声预激活），规避 REW 正弦扫频触发自适应均衡导致的 3 kHz 假性衰减。
- **AIAIAI TMA-2 Studio (`S05+E08` / `S05+E04`)**：基于与基准 `APM2 ANC` 的双机同步 A/B 实耳匹配（`HeadphoneABMatcher` v1.4）拟合为单槽位最小相位 JSON 预设，彻底脱离第三方 `AIAIAI EQ Machine`。
- **Sony WH-1000XM5 (`5128_XM5_ANC.json`) & AirPods 4 ANC (`5128_AP4_ANC.json`)**：采用 SoundGuys Lab B&K 5128 宽带实测；AirPods 4 将 `<100 Hz` 低频总提升限制在 `+1.2 dB` 以保护半入耳单元冲程。

### 2.2 6 套原生 ZL Equalizer 2 预设汇总（含 2.0 dB ISP 防削波余量）

预设归档目录：`~/Library/Application Support/AudioStage/Presets/ZL_EQ2_5128/`（同步至 `~/Library/ZL Audio/ZL Equalizer 2/Presets/`）。

| 预设文件 | 校准基准 / 测量源 | 段数 | Preamp (2.0 dB 余量) | 拟合精度 (RMS) | 实耳状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`5128_APM2_ANC.json`** | Earphones Archive B&K 5128 (720pt) | 9 段 | `-7.73 dB` | `0.39 dB` (40–6 kHz) | ✅ 主基准 |
| **`5128_APP2_ANC.json`** | Listener / Headphones.com `75dB` | 9 段 | `-7.87 dB` | `0.15 dB` (40–6 kHz) | ✅ 与 Max 2 一致 |
| **`5128_TMA2_S05_E08_v2_Final.json`** | 双机同步 A/B 对齐 `APM2 ANC` | 9 段 | `-9.77 dB` | `0.0031 dB` | ✅ 与 Max 2 高度一致 |
| **`5128_TMA2_S05_E04_v2_Final.json`** | 双机同步 A/B 对齐 `APM2 ANC` | 11 段 | `-6.03 dB` | `0.0161 dB` | ✅ 定版完成 |
| **`5128_XM5_ANC.json`** | SoundGuys Lab B&K 5128 (31-band) | 9 段 | `-6.83 dB` | `0.19 dB` (40–6 kHz) | 待复核 |
| **`5128_AP4_ANC.json`** | SoundGuys Lab B&K 5128 (31-band) | 8 段 | `-7.63 dB` | `0.25 dB` (40–6 kHz) | 待复核 |

> 面向开源用户的 AI 制作耳机校准 EQ 完整提示词与工程红线，沉淀于 [耳机校准 EQ AI 制作指南](../guides/HEADPHONE_EQ_AI_PROMPT_GUIDE.md)。

## 3. BRIR 工程验收指标规范（8 项硬指标）

| 指标维度 | 验收标准（目标） | 说明与原因 |
| :--- | :--- | :--- |
| **音频格式与布局** | `48 kHz` / 32-bit IEEE Float WAV；`14ch HeSuVi` 或 `22ch 7.1.4` | 严格对齐 `BRIRLibrary.remapToCanonical22` 规范顺序 |
| **数值完整性** | `NaN / Inf = 0` | 保证卷积引擎实时安全无爆音 |
| **预振铃抑制** | `PrePeak (-0.5 ms)` **`≤ -45 dB`**（Dry 类 `≤ -60 dB`） | 防止瞬态模糊、塑料感与异味 |
| **同侧声道能量对称性** | `|Ipsi (FL->L vs FR->R)|` **`≤ 0.30 dB`** | 防止立体声声像整体偏左或偏右 |
| **中置声道能量对称性** | `|Center (C->L vs C->R)|` **`≤ 0.30 dB`** | 防止电影对白或 Center Focus 人声偏心 |
| **ITD 左右对称性** | `|ITD_FL - ITD_FR|` **`≤ 40 µs`**（`≤ 2 samples @ 48 kHz`） | 保障前置声像结像居中且对称 |
| **前置响度对齐残差** | `|AutoLevel residual|` **`≤ 0.05 dB`** | 切换不同 BRIR 预设时无明显响度跳变 |
| **`Room Tail` 切档稳定性** | `Tight (90 ms)` 至 `Full (500 ms)` 频段漂移 `≤ 0.50 dB` | 确保 App 5 档 `Room Tail` 只改变空间尾音而非音色 |

### 3.1 虚拟房间、LFE 与加载后验收（v3.12.0）

**虚拟房间**（`Scripts/build-ideal-room.py`，依据见[研究记录](../plans/post-v3.8.0/research/cinema-room-and-lfe.md)）
- 三间 `Virtual/* - Ideal` 是同一间房（7.4 × 9.4 × 4.0 m），只差音箱距离：Studio 1.5、Reference 2.0、Cinema 2.5 m。尺寸和布置已由用户固定，同一问题在多首作品里反复出现才改。
- `PrePeak` 约 −29 dB 属正常，来自 KU100 原始响应的起始部分。上表 −45 dB 的要求不适用，也不得对它们使用 `clean_pre_peak`。
- 只允许约 300 Hz 以下的全声道公共校正。混响、尺寸等标准只用来防错，不当作准确度目标。
- 另查：镜像源与射线追踪互相吻合、能量守恒、各音箱混响一致、无孤立回声、重建逐字节一致；清晰度和侧向反射以能量模型比较，双耳实测的单频值会随机起伏 1–2 dB；低频同时看 1/6 倍频程。
- `Room Tail` 漂移只作提示，不单独否决一间房。

**在应用加载之后再量一次。** 应用会重采样、截尾、对齐中置并平衡响度，只量文件不够。关键项在 48 和 96 kHz 各核对一次。

**响度与 LFE 的顺序**
1. 先平衡响度：只按前方左右 150 Hz–6 kHz，目标 −3.5 dB，不计 LFE。Built-in 用同一方法降到相同响度，Atmos 和立体声都是。
2. 再校准 LFE：以平衡后的 L、C、R 在 40–80 Hz 的平均为基准，带内高 10 dB（ITU-R BS.775 附件 7），限在 −6 至 +8 dB。反相能多出至少 1 dB 低频时才反相。
3. 苹果解码器不加这 10 dB，由 AudioStage 补，不得重复。房间文件不含 LFE，也不为它预留低频。
4. Bypass 不含 LFE，避免过载；Match Dry Level 测量时给干声计入同比例的 LFE。

### 3.2 立体声上混 Surround 7.1.4（v3.12.0）

```mermaid
flowchart LR
    IN["立体声"] --> AN["8 频段分析 · 方向与扩散度"]
    AN --> EN["一阶 Ambisonics 编码"]
    EN --> DE["解码到 11 只音箱"]
    DE --> EQ["Focused 或 Spacious 固定滤波与增益"]
    EQ --> RM["房间卷积"]
```

- 分析与编码来自 UpmixRT（MIT，提交 `ca5d08d`），解码系数沿用其 7.1.4 布局；固定滤波与各路比例是本项目调定的。为避免低采样率无声，`FilterBank.cpp` 的分频点限制在采样率的 0.45 倍以内，44.1 kHz 以上不变。
- 两种声音共用同一套引擎，只差固定参数：`Focused` 为调音版 D，默认；`Spacious` 为 C。声音已由用户听定，**不得单项微调**，改动须重新试听整体协调感。
- 固定输出增益使两种声音与 Nearfield 等响：`Focused` 约 +2.3 dB，`Spacious` 约 +2.7 dB。不做动态响度调整。
- **不产生 LFE**，低频留在 11 只主音箱里，§3.1 的 LFE 校准与它无关。双耳低频相对 Nearfield：20–120 Hz 相差不超过 0.8 dB；120–250 Hz 在 Reference、Studio 低 0–0.7 dB，在 `Cinema - Ideal` 低 1.1–1.4 dB，原因未查。
- 按输出采样率运行，不降采样；48 kHz 下新增延迟 448 帧，约 9.3 ms。
- 22 声道房间使用全部 11 只音箱；7 与 14 声道房间把天空声折叠进其他音箱。房间须有完整的环绕响应，否则按 Nearfield 播放，不改写用户的选择。
- 调音与测量依据见[审阅回执](../plans/post-v3.8.0/research/upmix-research-review.md)第 18–29 节。

## 4. Step 2 跨耳机单盲听测结论（2026-12-17）

实验采用单盲对照设计（[盲测方案](../reports/STEP2_BRIR_BLIND_TEST_GUIDE.md) / [盲测报告](../reports/STEP2_BRIR_BLIND_TEST_REPORT.md)），覆盖 **`APM2 ANC`** 与 **`TMA-2 S05+E08`** 两副已校准耳机、**Apple Music 无损立体声 + 杜比全景声 7.1.4** 双曲库，共 4 组独立盲听矩阵，**3 组实验均取得 4/4（100%）跨耳机、跨制式完全一致结论**：

1. **Group 01（Dry 消声室基准）**：`Current_Dry` 完胜 `Exp_Dry_V1_MinPhaseSym`（4/4）。
   - **成因与决策**：`Exp_Dry_V1` 强制纯最小相位化 + 左右镜像（`DRR5ms +99.9 dB`）抹除了 KU100 自然头部衍射过量相位与微尾音（`DRR5ms +30.2 dB`），导致声场发窄、脱头感退化。**定版决策**：以现行 `Dry` 为母本保留自然相位，仅清理 `-0.5 ms` 预振铃并做宽带 Ipsi/Center/ITD 精确对齐。
2. **Group 02（BBC 专业控制室）**：**`Exp_BBC_V2_GentleReg` 夺冠 > `Current_BBC` > `Exp_BBC_V1_DirectNatural`**（4/4）。
   - **成因与决策**：`V2_GentleReg`（`6–16 kHz = -1.41 dB`、`dITD = 21 µs`）在自然耐听与通透清晰间取得最佳平衡；`V1_DirectNatural`（`-2.41 dB`）高频偏闷发空一致垫底。**定版决策**：正式转正 `Exp_BBC_V2_GentleReg` 为 `Atmos - BBC Reference Studio.wav`。
3. **Group 03（ASH 影院空间）**：**`Current_ASH` ≈> `Exp_ASH_V2_GentleReg` > `Exp_ASH_V1_DirectNatural`**（4/4）。
   - **成因与决策**：`Current_ASH`（`DRR +8.4 dB`、`6–16 kHz = -0.22 dB`）结像聚焦、适合纯音乐与人声；`Exp_ASH_V2`（`DRR +7.9 dB`、`6–16 kHz = -1.08 dB`）厅堂包裹感与电影空间感更强；`V1` 因 `187 µs` ITD 偏差出现明显左偏一致垫底。**定版决策**：将 ASH 拆分为极简命名的双预设——精准聚焦版 **`Atmos - ASH Cinema.wav`** 与厅堂包裹版 **`Atmos - ASH Cinema Room.wav`**，均彻底修复 Ipsi/Center/ITD 偏心。
4. **跨耳机脱头感验证**：在两副物理结构迥异的耳机上均实现完全脱头感与高度一致的音色/声场表现，验证了 Route B 两层解耦模型的有效性。

## 5. 正式上线 9 套生产 BRIR 客观验收表（2026-12-17）

- **构建与校验脚本**：`Scripts/build-production-brirs.py`
- **原版备份目录**：`~/Library/Application Support/AudioStage/Backup_BRIRs_v3.3.3/`（完整保留 v3.3.3 原版 5 个 `.wav`）
- **正式上线目录**：`~/Library/Application Support/AudioStage/BRIRs/`（个人自定义扩展目录：`BRIRs/Personal/`）
- **统一命名规范（A1 + T2）与 3 分区 Engine 菜单**：
  - **Engine 菜单结构**：分为 `Built-in`、`BRIR Presets`（9 套正式预设）与 `BRIR Personal`（扫描 `BRIRs/Personal/`，支持后续导入个性化 HRTF/BRIR）三块。
  - **BRIR 预设（A1）**：采用 `<空间层级> - <名称>`，菜单按空间开阔度递增排列（`Reference → Studio → Cinema → Hall`；其中 `Studio` 按 `Calypso → BBC → WDR → Salford` 排序），自带 `· 7.1 / 7.1.4` 徽章；兼容自动迁移旧版持久化文件名。
  - **`Room Tail`（T2）**：与房间名彻底解耦，采用匹配 `32 ms`–`800/1000 ms` 预设的纯时间尺度：`Min · 32 ms` / `Short · 100 ms` / `Medium · 220 ms` / `Long · 450 ms` / `Full · 1.0 s`。

| 正式 BRIR 预设 | 格式 / 时长 | `PrePeak (-0.5ms)` | `Ipsi` | `Center` | `dITD` | `6–16 kHz` | `Tail Drift` | 8 项验收 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`Reference - Dry.wav`** | `22ch / 32 ms` | `-193.4 dB` | `+0.00 dB` | `-0.00 dB` | `0 µs` | `-0.47 dB` | `0.00 dB` | ✅ PASS |
| **`Studio - Calypso.wav`** | `14ch / 500 ms` | `-190.3 dB` | `+0.00 dB` | `-0.00 dB` | `0 µs` | `-0.67 dB` | `0.00 dB` | ✅ PASS |
| **`Studio - BBC.wav`** | `22ch / 336 ms` | `-190.8 dB` | `-0.00 dB` | `+0.00 dB` | `21 µs` | `-1.42 dB` | `0.00 dB` | ✅ PASS |
| **`Studio - WDR.wav`** | `14ch / 500 ms` | `-192.6 dB` | `-0.00 dB` | `+0.00 dB` | `0 µs` | `-0.25 dB` | `0.02 dB` | ✅ PASS |
| **`Studio - Salford.wav`** | `14ch / 500 ms` | `-187.6 dB` | `-0.00 dB` | `+0.00 dB` | `0 µs` | `-1.64 dB` | `0.01 dB` | ✅ PASS |
| **`Cinema - ASH Focus.wav`** | `22ch / 500 ms` | `-190.9 dB` | `+0.00 dB` | `+0.00 dB` | `0 µs` | `-0.24 dB` | `0.01 dB` | ✅ PASS |
| **`Cinema - ASH Hall.wav`** | `22ch / 500 ms` | `-189.4 dB` | `-0.00 dB` | `-0.00 dB` | `0 µs` | `-1.08 dB` | `0.01 dB` | ✅ PASS |
| **`Cinema - ASH Wide.wav`** | `22ch / 500 ms` | `-188.7 dB` | `+0.00 dB` | `+0.00 dB` | `0 µs` | `-1.54 dB` | `0.08 dB` | ✅ PASS |
| **`Hall - WDR.wav`** | `14ch / 800 ms` | `-189.5 dB` | `+0.00 dB` | `-0.00 dB` | `21 µs` | `-0.31 dB` | `0.09 dB` | ✅ PASS |

> 所有文件均为 `48 kHz / 32-bit IEEE Float WAV`，`NaN/Inf = 0`，`AutoLevel` 残差 `0.00 dB`。

## 6. AudioStage v3.6.1 配套工程升级

结合 Step 2 实测暴露的两处边界工况，`AudioStage v3.6.1` 同步合入以下两项工程加固：

1. **首次遇到新输出设备 42% 安全初始化音量**：
   - 在 `PreferencesStore` 中持久化 `knownDeviceUIDs`（首次升级时自动从历史 `enabledDeviceUIDs ∪ deviceProfiles` 迁移已记录设备）。
   - 当系统首次检测到从未接管过的新物理输出设备（含新耳机、新外置声卡或首次切入 `7.1.4` 虚拟接收器）时，自动将物理输出与 BlackHole 虚拟接收器音量安全初始化为 **`42%` (`0.42`)**，彻底杜绝默认 `100%` 满音压轰耳；已记录的常用设备保留用户原有音量，不做干预。
2. **BRIR Auto Level `-3.5 dB` 瞬态防削波余量**：
   - 在 `BRIRLibrary.computeFrontBroadbandAutoLevelGain` 中内置全局 `-3.5 dB`（`0.668344`）安全余量，解决高动态曲目（如 *Hotel California*、*Time*）在多声道卷积叠加时偶发少量瞬态削波的问题。
3. **Signal Monitor Stereo 真实虚拟扬声器视图与窗口尺寸范围扩展**（v3.6.1 当时的实现。`SurroundHRTFEngine` 与 Surround 4.0 / 6.0 已在 v3.12.0 移除，由 §3.2 取代；窗口现为 3D 声场视图）：
   - 在 `MIMOConvolverEngine`、`SurroundHRTFEngine` 与 `RealtimeRenderEngine` 中新增零空载开销（仅在 Signal Monitor 打开时激活）、RT-safe 的立体声虚拟扬声器按声道 RMS 与位掩码遥测（兼容 BRIR 与 Built-in 双引擎，以及 Atmos 7.1.4 模式下播放 Stereo 曲目）。
   - `SignalMonitorWindowController` 采用动态显隐方案：`Off/Bypass` 显示直通 `L/R`；`Nearfield` 显示前弧 `L/R` 或 `L/C/R`（随 `Center Focus`）；`Surround 4.0 / 6.0` 显示实际激活的 4–7 只环绕虚拟扬声器极坐标环。窗口尺寸限制同步调整为默认 `420×244`、最小 `348×216`、最大 `820×460`，支持等比缩放。

## 7. 版本演进日志

- **`v1.0-draft` (2026-12-16)**：确立 Route B 两层解耦架构；完成现行 5 个 BRIR 只读基线体检。
- **`v1.0-exp` (2026-12-16)**：完成 5 个隔离实验 BRIR 生成与客观验收；固化 6 配置耳机清单。
- **`v1.0.5-step1` (2026-12-16)**：完成首批 B&K 5128 原生 ZL Equalizer 2 JSON 预设与 `2.0 dB` ISP 防削波余量升级；完成 `APM2 ANC` 与 `APP2 ANC` 实耳对齐验收；新增 `HEADPHONE_EQ_AI_PROMPT_GUIDE.md`。
- **`v1.1-final` (2026-12-17)**：完成 TMA-2 (`E08`/`E04`) 预设定版、Step 2 跨耳机单盲听测（4/4 全票一致结论）、Step 3 正式 6 套生产 BRIR 全量重构与 8 项客观校验通过（含 ASH 拆分双预设），以及 `AudioStage v3.6.1` 安全初始音量与 `-3.5 dB` AutoLevel 余量上线。
- **`v1.2-final` (2026-12-17)**：扩充至 9 套正式 BRIR（新增 `Studio - Salford`、`Cinema - ASH Wide`、`Hall - WDR` 800 ms，按空间开阔度递增排序）；`Room Tail` 升级至 `1.0 s` 档位；Engine 菜单升级为 `Built-in` / `BRIR Presets` / `BRIR Personal` 三分区；Signal Monitor 升级为 Stereo 真实虚拟扬声器动态视图并扩展窗口尺寸限制（`348×216` 至 `820×460`）。
- **2026-12-31**：新增 §3.2，记录立体声上混 Surround 7.1.4，标明 Surround 4.0 / 6.0 与 `SurroundHRTFEngine` 已移除。
- **2026-12-30**：新增 §3.1；三间 Ideal 改为同一间大房间，LFE 按房间校准，Built-in 与房间同响度。
- **2026-12-29**：`Hall - WDR` 的源由 ASH `R11 C2` 换为混响更短的 `R11 C1`，用户同响度试听后决定。制作流程和文件名不变。
