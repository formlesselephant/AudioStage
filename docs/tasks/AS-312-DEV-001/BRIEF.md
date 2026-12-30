# AS-312-DEV-001 · 立体声上混实时版

签发：AS-LEAD-01 · 2026-12-30 · 轮次 r1。执行：GPT。审核、合入、安装：主会话。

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
- 不改开发树、研究目录和试听包。不推送、不安装、不启动应用、不放音、不碰音频设备和系统设置，不读取用户真实偏好。

## 信号链

- Spacious：立体声 → UpmixRT 7.1.4 → R7 的 C（257 抽头）→ 固定输出增益。
- Focused：同上，在 C 之后加 R9 的 D（513 抽头，只作用于前 L/R 共有声）→ 固定输出增益。
- LFE 恒为零。两种声音的总延迟相同。

两种声音各用一个固定输出增益，与 Nearfield 等响，互相切换也等响。按 Reference - Ideal 用 R10 五首和 R8 三首整曲各核定一个常数，预计 C 约 +2.7 dB、D 约 +2.3 dB；不做动态响度调整。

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

## 应用接入

- 模式名 `Surround 7.1.4`，存储值 `surround714`。菜单为 Off、Nearfield、Surround 7.1.4。除下面的 Sound 外不加新开关和参数。
- 声音选项：原 Wide Envelopment 那一行换成缩进的 `Sound` 行，用系统的 `NSSegmentedControl`，两段 `Focused`、`Spacious`，样式与现有 `Mode` 行一致。只在 Surround 7.1.4 可用并选中时显示。
- 声音选项随设置、配置档和预设保存，存储值 `focused`、`spacious`。缺失或无法识别时用 `focused`，不得因此判为损坏。切换后立即生效并平滑过渡，上混不重跑、不中断。
- Signal Monitor 与状态文字里的模式写成 `Surround 7.1.4`，不另加声音名称。
- 删除 Surround 4.0、6.0、`Wide Envelopment` 及只为它们服务的代码（含 `SurroundHRTFEngine`）、测试和文字。
- 旧设置、旧配置档、旧预设里的 `surround4`、`surround6` 读成 `surround714`，不得因此判为损坏。旧的 Wide Envelopment 字段读入时忽略。
- `Center Focus` 只用于 Nearfield，在新模式中不可用，保留用户原有的选择。
- 22 声道房间喂满 11 只音箱。7 与 14 声道房间沿用 `renderAtmos714` 已有的天空折叠。4 声道房间和 Built-in 不支持新模式：菜单项不可选，已选中时回落 Nearfield，换回支持的房间后恢复。沿用现有的回落机制。
- Signal Monitor 显示 11 只音箱，复用 Atmos 7.1.4 的显示。
- 核对 Auto Level、防削波和响度匹配在新模式下仍正确。
- `Resources/licenses` 加入 UpmixRT 的 MIT 许可全文和来源提交 `ca5d08d`，并核对打包脚本会带上。

## 测试

用 `Scripts/test-isolated.sh`。新增测试覆盖：与 C、D 的一致性（参考数据由 R7、R9 代码生成合成信号的小文件，不把歌曲放进仓库）、块长无关、各采样率、换房间只跑一次上混、模式切换与声音切换无跳变、声音选项的保存与读取、Off/Nearfield/Atmos 与基线逐样本相同、旧设置迁移、不支持的房间回落。全套测试通过。不做多层互审，不加与本任务无关的保护和重构。

## 交付

本分支上的本地提交，以及一份 `docs/tasks/AS-312-DEV-001/REPORT.md`，写明：改了哪些文件、与 C、D 各自的残差、两种声音的固定增益、各采样率偏差、延迟、CPU 数据、测试总数与结果、已知问题和未做的事。

要求本身有误或互相冲突时，先指出并停下，不自行改目标。
