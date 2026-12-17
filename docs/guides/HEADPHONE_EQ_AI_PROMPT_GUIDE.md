# AudioStage 耳机校准 EQ 制作指南（AI 提示词模板）

> 适用场景：为 **AudioStage**（v3.6+ 两层解耦声学架构）的 Layer 2 后置 AU 槽位制作高精度、跨耳机音色一致的最小相位参数均衡器（PEQ）校准预设，推荐搭配开源免费插件 **[ZL Equalizer 2](https://zl-audio.github.io/plugins/zlequalizer2/)**（AU 格式，Apple Silicon 原生）。

## 1. 为什么要做 Layer 2 耳机校准？

AudioStage 采用 **两层解耦声学架构**：
- **Layer 1（AudioStage 内置 BRIR）**：只负责双耳空间定位（ITD/ILD/耳廓线索）与自然房间声学，不预设任何特定耳机的音色补偿。
- **Layer 2（后置 AU 槽位 PEQ）**：把你手头的耳机先校准到统一的中性参考曲线 **`B&K 5128 DF + -0.8 dB/oct Tilt`**（以 `1 kHz` 为旋转轴，`60 Hz ≈ +3.2 dB`，`8 kHz ≈ -2.4 dB`）。

这样做完后，无论你切到 `Layout · Off` 听直出立体声，还是开启房间 BRIR / Atmos 空间音频，不同耳机之间都能保持高度一致、自然耐听的参考音色。

## 2. 给 AI 的标准提示词模板（直接复制使用）

将下方提示词中的 **`【你的耳机型号与状态】`** 替换为你的具体耳机（务必注明代数、耳罩/耳套型号、是否开启 ANC、连接方式），发给支持联网搜索与代码计算的 AI 即可：

```text
请为我的耳机制作一套用于 macOS AudioStage（后置 AU 槽位，宿主插件为 ZL Equalizer 2）的专业级最小相位耳机校准 PEQ 方案，并严格遵守以下声学工程规范：

【目标耳机与使用状态】
- 耳机型号与版本：【例如：Apple AirPods Max（2代 USB-C）/ Sony WH-1000XM5 / Sennheiser HD 650】
- 佩戴与降噪状态：【例如：ANC 开启 / 原装耳罩 / 正常室内听音音量约 75 dB SPL】
- 目标插件：ZL Equalizer 2（Minimum Phase，12 dB/oct 标准二阶 RBJ 滤波器，静态 PEQ）

【一、测量数据源筛选红线（按优先级，严禁编造数据）】
1. 首选原生、未补偿的 **B&K 5128** 实测曲线（优先顺序：Listener / Headphones.com 5128、Earphones Archive 5128、Crinacle Hangout 5128、SoundGuys Lab 5128）。
2. 若该耳机无 B&K 5128 数据，次选 **GRAS 43AG / 45CA（KB5000/KB501X）**（如 Oratory1990、Headphones.com、Crinacle），并在输出中明确标注测试人头型号与对应目标曲线换算关系。
3. **自适应 EQ / 主动降噪耳机防坑（极重要）**：对带自适应均衡的耳机（如 AirPods Pro 2/3、AirPods 4、AirPods Max 等），必须优先采用**宽带粉红噪声/M-noise 预激活**的实测数据（例如 Listener 75 dB SPL 或 SoundGuys 宽带测试），严禁直接套用未经预激活的 REW 正弦扫频数据（会导致 2–4 kHz 出现 3–4 dB 假性衰减）。
4. 必须先核验测量数据的补偿状态（Raw 未补偿 vs 已 DF 补偿），绝不可在已补偿曲线上二次叠加 DF 参考曲线。

【二、统一目标曲线与拟合约束】
1. **参考目标曲线**：官方 `B&K 5128 DF`（如 AutoEq `Diffuse field 5128.csv`）叠加 **`-0.8 dB/oct` 线性倾斜**（以 `1000 Hz` 为 `0 dB` 锚点，60 Hz 约 +3.2 dB，8 kHz 约 -2.4 dB）。
2. **平滑预处理**：对高分辨率原始曲线（>200 点）先做 `1/6 octave` 心理声学平滑后再拟合，避免追逐耦合器微毛刺。
3. **最佳段数甜点（8–10 段）**：
   - **20 Hz – 6 kHz**：用 7–9 段低/中 Q 值滤波器（`Q ≤ 3.0`，单段增益控制在合理区间）精细贴合，目标 40–6 kHz 残差 RMS ≤ 0.4 dB。
   - **6 kHz 以上（严禁过拟合）**：仅允许使用 1 段宽带 High Shelf（`Q ∈ [0.65, 0.85]`）控制整体明暗趋势，**严禁**在 6 kHz 以上放置高 Q 窄带峰谷去追逐单一人头的耳道共振。
   - **窄带耦合谷豁免**：若耳机在 4–6 kHz 存在典型的耳罩/耳道相位抵消窄谷（如 AirPods Max 约 4.8–5.0 kHz），必须降低该窄带权重，严禁强行 +8~12 dB 硬拉。
   - **半入耳/开放式低频保护**：对非密封半入耳（如 AirPods 4）或小口径单元，100 Hz 以下总提升不得超过 `+2 ~ +3 dB`，防止大动态破音失真。

【三、防削波与插件参数锁定】
1. **Preamp（Output Gain）计算红线**：必须等于 **全频段正向增益最大峰值 + 2.0 dB 瞬态/采样间峰值（ISP）余量** 的负值（例如最大正增益为 +5.7 dB，则 Preamp 设为 `-7.7 dB`），确保播放大动态交响乐或无损母带时零削波。
2. **ZL Equalizer 2 全局设置锁定**：
   - `Filter Structure` = `Minimum Phase`（零延迟、无预振铃、禁用 Parallel）
   - 所有频段 `Dynamic EQ` = `Off`（纯静态 PEQ）
   - `Auto Gain (AGC)` = `Off`（避开内置 0 dB 硬削波器）、`Static Gain` = `Off`
   - `Order` = `12 dB/oct`（标准二阶双二阶滤波器）、`Gain Scale` = `100%`、`Lookahead` = `0 ms`

【四、交付格式】
1. 说明所选测量源、人头型号、拟合前/后 40–6 kHz 均方根误差（RMS）及关键频点残差；
2. 给出完整的参数表（`Preamp`、`Band`、`Type (LS/PK/HS)`、`Freq (Hz)`、`Gain (dB)`、`Q`）；
3. 如支持文件生成，请按 ZL Equalizer 2 原生 JSON 预设格式（`format: "ZLEqualizerPreset"`, `version: 1`）直接导出 `.json` 预设文件。
```

## 3. 导入 ZL Equalizer 2 与快速验收

### 3.1 导入路径（macOS）
ZL Equalizer 2 的原生预设目录为：
```text
~/Library/ZL Audio/ZL Equalizer 2/Presets/
```
你可以在插件顶部的 Preset Browser 中点击右上角 **文件夹图标（Reveal Folder）** 直接打开该目录，把 `.json` 预设文件（或整个分组文件夹）拖进去后重新打开 Preset Browser 即可一键加载。

### 3.2 验收检查清单（AudioStage 内）
1. **正确关闭空间层**：保持 AudioStage 总 `Bypass` 为**关闭**，在菜单栏中将 **`Layout` 设为 `Off`**（这样只关闭空间卷积，保留后置 `ZL Equalizer 2`）。
2. **检查插件顶部状态栏**：确认显示 `Minimum Phase`、`100%`、对应的负 `dB` 增益，且无动态环激活。
3. **听感验收**：使用粉红噪声与熟悉的人声/交响曲目，仅点击 **ZL Equalizer 2 右上角电源图标** 做开/关对比（注意把系统音量拉齐到同一主观响度）。若播放交响乐高潮时右侧峰值表接近 `0 dB`，可将 Output Gain 再下调 `1 dB`。
4. **低 CPU 建议**：调校验收完成后，可在 ZL Equalizer 2 界面中关闭 Pre/Post 实时频谱显示（FFT Analyzer），进一步降低实时音频线程的 DSP 占用。
