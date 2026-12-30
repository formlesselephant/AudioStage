# AS-312-DEV-001 r1 · 修订 3 · 本地交付

基线 `c31c817`，相对 `5d6e855` 只有任务书变更。分支 `v312/upmix-r1`。作者离线验证，未合入、推送、安装、启动应用、放音或操作音频设备。审核及后续交付归 AS-LEAD-01。

## 实现与界面

- `Package.swift`、`Sources/UpmixDSP/`：独立 C++17 目标，移植 UpmixRT ca5d08d 的分析与编码，二阶 IIR 使用独立适配层，不链接 JUCE。按解码矩阵的左右对称性复用线性 FIR；前 L/R 共有声另算 D 相对 C 的差量，其余通路等时延。两种声音均不生成 LFE。`Resources/licenses/UpmixRT.txt` 与 `Scripts/build-app.sh` 加入 MIT 全文、来源和打包步骤。
- `Sources/AudioStage/Audio/{SurroundBus,RealtimeRenderEngine,MIMOConvolverEngine,AudioPipelineCoordinator}.swift`：每个立体声回调一次上混，两个房间共用平面缓冲。声音切换约 30 ms，Layout 进入先填延迟再用约 40 ms 平滑过渡，退出淡完停算；彻底旁通、换采样率、停用立体声时清历史。22ch 按 11 路，7/14ch 沿用 Atmos 的高度折叠。删除 SurroundHRTFEngine 和专用故障脚本。Auto Level 仍由房间准备阶段统一施加，匹配与防削波仍读取处理后信号，切 Sound 使旧增益请求失效。
- `App/{AppController,RoomSelection}.swift`、`Persistence/{PreferencesStore,PresetLibrary}.swift`、`UI/{PanelContent,StatusBarController,SignalMonitorWindowController,SoundFieldView}.swift`：新模式、声音保存、旧数据迁移、回落和恢复、11 位监视掩码。Built-in、无环绕的房间不改写所选模式。更新两份 README。截图：[Off](screenshots/off.png) · [Nearfield](screenshots/nearfield.png) · [Surround 7.1.4](screenshots/surround714.png) · [Built-in 回落](screenshots/builtin.png)。测试窗口离屏渲染，同为 720×860 像素。
- `Tests/AudioStageTests/`：新增 UpmixTests、UpmixPersistenceTests、UpmixRegressionTests、合成参考 UpmixReference.f32；调整面板、监视、房间、配置、LFE、Nearfield 与旁通相关测试，移除仅验证旧路由的断言和 SpatialTransitionBoundaryTests。具体文件以本提交 `git show --stat` 为准。

## 48 kHz 一致性

[reference.py](reference.py) 用批准的 Python `-B` 环境在工作树根运行；导入 R7/R9 路径生成固定种子 312 的合成参考，含同相、单边、反相、静音、脉冲和噪声，前后留零，不含歌曲。10,240 帧 × 24 个 Float32（输入两路、C 和 D 各 11 路）。扣除 448 帧和固定线性增益，按 10 log10(误差平方和 / 参考平方和) 比较重叠区。固定 512 与混合 1/7/133/63/513/31/8192 帧结果逐样本相同。

| dB | L | R | C | Ls | Rs | Lb | Rb | Tfl | Tfr | Trl | Trr |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Spacious / C |−135.13|−133.92|−134.73|−134.45|−134.12|−133.61|−133.68|−135.91|−133.30|−135.17|−133.66|
| Focused / D |−135.11|−133.74|−134.81|−134.48|−134.21|−133.53|−133.57|−135.76|−133.23|−135.18|−133.72|

## 固定增益

Reference - Ideal 的 SHA-256 为 `670215380486d2197e740286928245cc50d99bdf742228068b877b3a4e9254b9`。按原始立体声同段生成 Nearfield，R10 取 45 秒、R8 取整曲。每项求 Nearfield 双耳响度减相应未补偿版本响度，八项等权 dB 算术平均。剩余 = 固定增益 − 该项所需增益，正数表示比 Nearfield 响。无按曲调整。

| 材料 | C 所需 dB | C 剩余 dB | D 所需 dB | D 剩余 dB |
|---|---:|---:|---:|---:|
| R10 What Was I Made For |2.6570|+0.0825|2.1212|+0.1961|
| R10 Hotel California |2.9843|−0.2448|2.5821|−0.2648|
| R10 Fragments of Time |2.7404|−0.0009|2.3963|−0.0790|
| R10 Elizabeth Taylor |2.4688|+0.2707|2.1004|+0.2169|
| R10 Motherboard |2.7435|−0.0040|2.4511|−0.1338|
| R8 Hotel California |3.2476|−0.5080|2.6255|−0.3082|
| R8 What Was I Made For |2.5810|+0.1586|2.0923|+0.2250|
| R8 Touch |2.4936|+0.2459|2.1696|+0.1477|
| **固定** |**+2.73953449**|0 平均|**+2.31731803**|0 平均|

## 采样率和新增延迟

每档测 20 Hz–16 kHz 每 10 Hz 的固定 FIR 幅频，包括 C 前共有声与 D 级联；表为相对 48 kHz 最大绝对偏差。分析时常按秒，去相关按采样率比例取整。两种声音相同的新增延迟为 64 帧分块加两级线性相位半长，脉冲峰复核；不含原有 BRIR 调度、限幅或设备延迟。

| kHz | 帧 | ms | 最大偏差 dB |
|---:|---:|---:|---:|
|44.1|417|9.456|0.003513|
|48|448|9.333|0|
|88.2|769|8.719|0.001005|
|96|832|8.667|0.000242|
|176.4|1475|8.362|0.001007|
|192|1600|8.333|0.000364|

## CPU 与验证

Apple M5，arm64 Release，离线 processIO，Reference - Ideal、Full、Auto Level 和遥测开启，无插件。每格为耗时占块时长百分比，**平均 / 最慢 1% 的均值**，预热 600 回调后取 3,000 次，最慢取 30 次。Atmos 使用离散多声道输入。最高平均相对倍数约 1.36。

| kHz / 帧 | Atmos | Focused | Spacious |
|---|---:|---:|---:|
|48 / 128|1.92 / 4.00|2.41 / 4.57|2.42 / 4.55|
|48 / 512|1.93 / 2.10|2.40 / 2.59|2.40 / 2.58|
|96 / 128|4.12 / 15.88|5.58 / 17.18|5.58 / 17.25|
|96 / 512|4.10 / 4.44|5.56 / 5.94|5.55 / 5.94|

- `bash Scripts/test-isolated.sh build`，再 `bash Scripts/test-isolated.sh run --no-parallel`：46 套、318 项通过，0 失败。CPU 测试需事先把已核验房间复制为 `.build/Reference - Ideal.wav`，缺失则不计时。实测日志 `.build/final-log`，增益 `.build/gains.txt`。并发跑时既有 PluginWindowSizeTests 曾出现编辑器构建次数断言失败，未改其断言，串行全套连续两次通过。初测中换房测试误读未开启计量的 incoming，改为同房双路径与单房 PCM 对消；保护测试使用足以触发限幅的合成 IR。
- Off、Nearfield、Atmos 用改动前同工具链生成的 48 kHz 输出 PCM SHA-256 逐字节回归，每种 32 × 512 帧。合成 4ch 房间不含中置，Center Focus 的实际分离由独立 CenterFocusTests 覆盖。换房并换声音检查计数和对消、旁通清空、模式切换、异常输入、折叠、LFE 独立性、匹配和防削波均通过。
- `Scripts/build-app.sh` 在 `.build/final-app` 构建并通过临时签名验证，包内许可与源文件 cmp 一致。未提交房间、歌曲或由歌曲生成的音频。

## 边界与回看

固定 FIR 的频响比较不等价于给非线性、内容相关的整个上混器定义单一频响；未做跨采样率的整曲听感判断。实时路径经作者静态检查：缓冲及系数在配置阶段准备，预热 Accelerate，回调无新增显式分配、锁、日志或 Objective-C 调用；未用动态分配探针或真机验证系统库内部行为。离线计时不是设备无过载保证。建议保留单房对消和串行 CPU 测量；未改协作规则。
