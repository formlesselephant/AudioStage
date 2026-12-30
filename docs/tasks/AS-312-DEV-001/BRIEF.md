# AS-312-DEV-001 · 立体声上混实时版

签发：AS-LEAD-01 · 2026-12-30 · 轮次 r1。执行：GPT。审核、合入、安装：主会话。

**修订 3 · 2026-12-30**：按执行者报告补全只读材料清单，写明固定增益的算法。声音与界面要求不变。

**修订 2 · 2026-12-30**：新增“界面与交互”一节，写明每种状态的表现，并改为保留用户的模式选择。

**修订 1 · 2026-12-30**：用户觉得 F 前方与整体不协调，改为同时提供 C 与 D 两种声音，F 退出。凡与旧版不同，以本文为准。

## 目标

做一个实时模式 Surround 7.1.4，替换 Surround 4.0 与 Surround 6.0，内含两种声音，共用同一套引擎，只差固定参数。**声音照搬，不再调。**

| 界面名称 | 离线版本 | 特点 |
|---|---|---|
| Focused，默认 | R9 / R10 的 D | 前方和人声实，声场稍小 |
| Spacious | R7 的 C | 声场更大，前方较松 |

## 工作位置

- 只在 `~/Developer/experiments/.worktrees/AudioStage/active/v312/AS-312-DEV-001-r1`，分支 `v312/upmix-r1`，可在本分支本地提交。
- 只读参考，都在 `~/Developer/experiments/AudioStage-Research/studies/`：`UpmixRT-R10/pack.py`（C、D 的生成方式）、`UpmixRT-R9/voice9.py`（D 的曲线）、`UpmixRT-R7/dsp.py`（C 的曲线）、`UpmixRT-R6/render.py`、`A311-R2-RT/r1/`（UpmixRT 源码 `src/`、桥接、滤波兼容层、许可）。成品参考 `~/Music/test/upmixtest-r10/`，每首 01 为 C、02 为 D。
- 另准只读以下材料，仅用于生成参考数据、核定固定增益和验证一致性：
  - `studies/UpmixRT-R6` 至 `UpmixRT-R10` 的全部源码与说明，以及它们导入的研究脚本；`studies/A311-R2-RT/r1/` 下已编译的 `upmixrt`，可运行。
  - 既有 Python 环境 `studies/A311-OSS714/r1/local/env/`，用 `-B` 运行，不安装或升级任何包；`/opt/homebrew/bin/ffmpeg` 只用于解码。
  - `~/Music/test/upmixtest-r8/`、`~/Music/test/upmixtest-r10/`。
  - 原始立体声，均在 `~/Music/test/`：`01. Eagles - Hotel California.m4a`、`11. Billie Eilish - What Was I Made For.m4a`、`02. Taylor Swift - Elizabeth Taylor.m4a`，以及 `Random Access Memories/` 下的 `07. Daft Punk & PAUL WILLIAMS - Touch.m4a`、`10. Daft Punk - Motherboard.m4a`、`11. Daft Punk & Todd Edwards - Fragments of Time.m4a`。
  - 房间 `~/Developer/experiments/.worktrees/AudioStage/development/v3.10-dev/build/candidates/ideal-3.12/reference/Reference - Ideal.wav`，SHA-256 `670215380486d2197e740286928245cc50d99bdf742228068b877b3a4e9254b9`，与已安装的同名房间一致。
- 研究脚本只作导入或 `check`，不运行其 `render`。所有新文件只写进本任务工作树；歌曲、由歌曲生成的音频和房间文件放在 Git 忽略的 `.build/` 下，不提交。
- 不改开发树、研究目录和试听包。不推送、不安装、不启动应用、不放音、不碰音频设备和系统设置，不读取用户真实偏好。

## 信号链

- Spacious：立体声 → UpmixRT 7.1.4 → R7 的 C（257 抽头）→ 固定输出增益。
- Focused：同上，在 C 之后加 R9 的 D（513 抽头，只作用于前 L/R 共有声）→ 固定输出增益。
- LFE 恒为零。两种声音的总延迟相同。

两种声音各用一个固定输出增益，与 Nearfield 等响，互相切换也等响。按 Reference - Ideal 用 R10 五首和 R8 三首整曲各核定一个常数，预计 C 约 +2.7 dB、D 约 +2.3 dB；不做动态响度调整。算法：八项各算“使该声音与 Nearfield 双耳响度相等的增益”，取 dB 的算术平均，并报告每一项的剩余差值。R10 没有 Nearfield，由原始立体声按同一段落生成。

## 声音要求

1. 48 kHz 下两种声音分别与离线 C、D 一致：扣除固定延迟和固定增益后，11 路逐路比较，残差不高于 −80 dB。达不到先说明原因，不放宽。
2. 44.1、88.2、96、176.4、192 kHz 都正确：滤波按 Hz 设计，时间常数和去相关延迟按时长换算。各采样率的频响与 48 kHz 在 20 Hz–16 kHz 相差 0.3 dB 内。
3. 新增延迟不超过 10 ms。11 路之间保持离线版的相对时间关系。
4. Off、Nearfield、Atmos 的输出与基线 `development/v3.12.0` 逐样本相同，延迟不变。

## 实时要求

- 音频线程不分配、不加锁、不写日志、不做 Objective-C 调用；支持任意设备块长和运行中变化的块长，结果与块长无关。
- 上混每个回调只运行一次。换房间交叉淡化时 active 和 incoming 两个房间共用同一份 11 路信号，不得各跑一遍状态。
- 与 Off、Nearfield 互切、Focused 与 Spacious 互切、换房间、改采样率、开始和停止播放时没有爆音、跳变或残留旧声音。静音时不产生非规格化数，异常输入不得让输出永久失效。
- 新模式关闭时不运行上混。
- CPU：同一台机器上，离线量处理时间相对实时的占比。新模式目标不超过 Atmos 7.1.4 的 1.5 倍，并报告 48 与 96 kHz、块长 128 与 512 的平均值和最慢 1% 回调。只在离线测试中量，不得对运行中的 AudioStage 采样。

语言自选。用 C++ 需要另立 SwiftPM 目标并保证 `Scripts/build-app.sh` 与测试脚本可用；移植成 Swift 也可以。固定的线性滤波可以合并，以减少延迟和计算。

## 界面与交互

以本节为准，不自行加控件、文字、动画或设置项。全部用系统标准控件，应用内只用英文。

**面板**，Stage 展开且当前为 Stereo 一侧时，`Tail` 下面依次是：

| 行 | 内容 |
|---|---|
| `Layout`，缩进 | 现有下拉菜单，三项按顺序：`Off`、`Nearfield`、`Surround 7.1.4` |
| Layout 下方只有一行，按当前生效的 Layout 二选一 | Surround 7.1.4：缩进的 `Sound` 行，`NSSegmentedControl`，两段 `Focused`、`Spacious`。Off 与 Nearfield：现有的 `Center Focus` 勾选框，可用条件不变 |

- `Sound` 行的构造、宽度、缩进与现有 `Mode` 行相同，占用原 `Wide Envelopment` 的位置，两行不会同时出现，切换 Layout 时面板高度不跳动。
- 分段提示：Focused 为 `Firm vocals and a solid front`，Spacious 为 `A larger space around you`。控件的辅助功能名称为 `Sound`。
- 当前为 Atmos 一侧时，Layout、Sound、Center Focus 都隐藏，与现在一致。

**操作**

| 操作 | 结果 |
|---|---|
| 选 Surround 7.1.4 | 立即平滑切换，Sound 显示上次的选择，首次为 Focused |
| 点 Focused 或 Spacious | 立即平滑切换，面板不关闭，房间不重新加载，随当前设备保存 |
| 从 Surround 7.1.4 换到 Nearfield 再换回 | Sound 与 Center Focus 各自保留原来的选择 |
| 音乐变成 Atmos 再变回立体声 | Layout 与 Sound 不变 |

**不支持的房间**：Built-in，以及没有环绕音箱的房间。现在的代码把 Built-in 当作支持环绕（`hasSurroundChannels ?? true`），新模式下须改为不支持。

- 菜单里 `Surround 7.1.4` 仍显示，但不可选，菜单项提示为 `Choose a room with surround speakers`。
- 原来选着新模式时，实际按 Nearfield 播放，面板、状态文字和监视窗口都显示 Nearfield。
- **用户的选择不改写**：现在 `AppController` 有两处把回落后的 Nearfield 写进偏好，须去掉。换回支持的房间后自动恢复 Surround 7.1.4。用户在回落期间自己选了 Off 或 Nearfield，则以新选择为准。

**文字**

- 状态行沿用现有格式：`Stereo · Surround 7.1.4 · Reference - Ideal`，不写 Sound 名称。
- 监视窗口显示 11 只音箱，位置与外观复用 Atmos 7.1.4，不显示 LFE；静音时音箱仍保留，规则与现在的立体声房间一致。来源仍写 `System Audio`、`Selected Apps` 或 `Stereo`，不得写成 Atmos 或 `7.1.4`。
- `README.md` 与 `README_CN.md` 的 Stage 一条补上 Surround 7.1.4 与两种声音。

## 应用接入

- 存储值：模式 `surround714`，声音 `focused`、`spacious`。声音随设置、设备配置档和预设保存；缺失或无法识别时用 `focused`，不得因此判为损坏。
- 旧设置、旧配置档、旧预设里的 `surround4`、`surround6` 读成 `surround714`，声音为 `focused`，不得判为损坏。旧的 Wide Envelopment 字段读入时忽略。
- 删除 Surround 4.0、6.0、`Wide Envelopment` 及只为它们服务的代码（含 `SurroundHRTFEngine`）、测试和文字。
- 22 声道房间喂满 11 只音箱。7 与 14 声道房间沿用 `renderAtmos714` 已有的天空折叠，监视窗口只显示实际发声的音箱。
- 切换声音时上混不重跑、不中断。
- 核对 Auto Level、防削波和响度匹配在新模式下仍正确。
- `Resources/licenses` 加入 UpmixRT 的 MIT 许可全文和来源提交 `ca5d08d`，并核对打包脚本会带上。

## 测试

用 `Scripts/test-isolated.sh`。新增测试覆盖：与 C、D 的一致性（参考数据由 R7、R9 代码生成合成信号的小文件，不把歌曲放进仓库）、块长无关、各采样率、换房间只跑一次上混、模式切换与声音切换无跳变、声音选项的保存与读取、Off/Nearfield/Atmos 与基线逐样本相同、旧设置迁移、不支持的房间回落与恢复、回落时不改写用户选择、“界面与交互”各种状态下该显示和隐藏的行。全套测试通过。不做多层互审，不加与本任务无关的保护和重构。

## 交付

本分支上的本地提交，以及一份 `docs/tasks/AS-312-DEV-001/REPORT.md`，写明：改了哪些文件、与 C、D 各自的残差、两种声音的固定增益、各采样率偏差、延迟、CPU 数据、测试总数与结果、已知问题和未做的事。附面板四种状态的离屏截图：Off、Nearfield、Surround 7.1.4、Built-in 回落；用测试离屏渲染，不启动应用。

要求本身有误或互相冲突时，先指出并停下，不自行改目标。
