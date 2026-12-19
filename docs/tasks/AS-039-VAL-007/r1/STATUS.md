# AS-039-VAL-007 r1 · DSP

Submitted · AS-039-VAL-007 r1 已冻结，待负责人独审。

- [REPORT.md](REPORT.md) 已复读核验末行、链接与产物摘要。报告 SHA-256 `6f2911d2a11b8e6287986b2670ac7181a29999865a1e1974a5b0c9a8f582928f`。
- 用户确认本项 LOAD-2 A 槽空闲、无其他重载并批准双槽。原会话原路径复核通过，A 内串行 timeline → spatial，各编译一次、审符号及依赖后执行一次，每场景独立两遍。命令与行号见报告。两遍一致；复现缺路静默、整块漏喂、旧标记回返及半样本参考差异；指定时间轴与淡化未复现错位。未验证真实文件、设备、AU、整链旁路恢复、听感或自然发生率。
- **A 槽已释放**。本人编译、探针与收尾命令均结束，无在途进程、等待者或屏障。两组 state 空，限定源码差异为空，R 保留至验收后另行确认。未改生产或索引，不重跑、不接力。

已领取，初次授权止于 LOAD-1。新会话，未参与原实现或对应审查；已知任务书假设。先冻结下述预期，后仅在固定对象点名测试中检索函数名；未读其他任务成果。

## 准备记录

- 开发根、development/v3.9.0、VAL Open 末行、r1 所有权及 0700 已核。`C=0a0d070de4869ef98b45fc73ee3a8dcd4b5392af` commit；Sources、Tests、plist 对象符合共同规则，模板 3.8.0 / 1。限定路径 C→HEAD diff、工作区及索引 status 为空。工具仅核可定位，未查询 SDK。
- `R=/private/tmp/AS-039-VAL-007-r1-44316a7`。排他创建，实名、归属、目录 0700 已核。original 各文件 `git show` 导出后再取同对象 `cmp`，不再改写。timeline、spatial 分组独立，各 src 仅三源，state/home/tmp/cache/out 空；不使用 defaults 或业务文件。夹具只接受本组名及固定绝对 state 两参。
- 两组 UnderTest 顺序按源行：PreferencesStore 1–34、72–128；RenderLifetime 全；TapInputLayout 1–50 补闭合；AUOutputSafety 1–7、14–71；PartitionSchedule、LookaheadPeakLimiter 全；BRIRLibrary 1、3–212、390–395、403–417、472–1033、1092–1121（入参 MemoryIR，等率通道取原上限，异率禁止，819 放开访问）；MIMOConvolverEngine 全（观测低通状态、后路增益、快捷与两入口次数、掩码）；RealtimeRenderEngine 1–825、846–2520（去 IOProc 注册，时钟置零，观测 D/L、淡化）。原行分段标注在源内。
- Fakes：RenderEvents 8–9、28、35，内存通知只允许 multichannel，监听及意外 HRTF 调用中止；真 Discrete71 不拼入，不挂 AU。静态核对路径：同率内存 → loadAndPrepare → MIMO → processIO 单缓冲 ABL，独立图、关闭门配置后开放、同步调用、关闭回收；另有直调单位卷积与位移。无真实文件、设备、配置或进程入口。仅静态准备，未证明能编译、运行、命中分支或满足数值判据。
- LOAD-1 结束时未占槽、未编译运行；后续单项授权与释放见页首。

### SHA-256

```text
original/
35ccea0ad201c44d66227eca05f7ef0e57badecc8766fce67e6ad017aea85be1 RealtimeRenderEngine.swift
02a9d7ef62bf214863b1da24d76c835d5ec774515ea5ee3176f5c73440f97a9a RenderLifetime.swift
8fe6891d04bce117c5fd773c15612931cd2616af0e5717c8bd33e37bbfb09ab7 RenderEvents.swift
a9d9ea238712f98310acfdd6124a49d3b1cba3d49c7e380fa642679fca35de3d TapInputLayout.swift
d72e120ffc623f7881cd11052289cdad405a7839634409d739da99007c8260ee AUOutputSafety.swift
5188101638ad3b48c90edd9ac419977664fdc5f815d9125a1d1df3a429cab8c0 PartitionSchedule.swift
befe2ca28648c98ed72db26d155705a7b7761c0e92427dc968219b8c9a631b0f LookaheadPeakLimiter.swift
bcb0356709e1a072ac28ad0435dff686cb11fba363f278f59ce55cd1ca1d823e BRIRLibrary.swift
7ca7eb66f550be5451b7ff9b6d4671192af0485871df58baec83c471817852fd MIMOConvolverEngine.swift
d5d2e7d63cca03986c519c102b0fd129934f506b3808d78572259d7acb47dc0d Discrete71HRTFEngine.swift
94eec05adf634aa5605b784c5f0edef7e8fd1b4982892cf9f4f4df30e2dfdf90 PreferencesStore.swift
两组分别持有同内容副本：
dccf08462bd7baaff02c56395560b2bddde696e95a02223ba00ab3137fe6ee5a src/UnderTest.swift
35c084a6b5924e491fa96cb0d335540aa769543e4d0865b7dd84770c6b38dee0 src/Fakes.swift
00f56f001df9be01a8ad9cf4a32d2124e503cbcb725bc740551e323ed4b6ec60 timeline/src/Probe.swift
d2c2f2107b47235a33c12a6f0fb07df8296734d5a818543d99bcb384598823d6 spatial/src/Probe.swift
```

## 阅读测试前冻结

- 176400/300：独立取 (300n mod 512)，n=0…127，预期互异、最大 508。双路非周期序列与单位 IR 按 Double 直接卷积、共同延迟逐帧比较，包括同延迟同引擎淡化全段；错位或峰误差 ≥2e−6 推翻。96k/300 房图分账调度 508、限幅 191、IR、AU、Dry，核实各项而非只看总和。整数、半样本和近整数 C 移位用实值共轭频谱独立参考，记录 FFT 长度、DC、Nyquist 实部投影和交替残差。
- 固定分支和清历史后逐通道脉冲，22 缺 C、4 缺右与完整对照；若接收后关键路静默丢失即反例，加载决定与最终双耳 ABL 必须同链。48k Surround 4.0 → Nearfield 用可辨后路、反相序列，8192 对 16×512，扣共同延迟后比逐样本增益及直接卷积，差 >2e−6 查首差与误差来源。
- 独立 96k/512，Focus 关、无旁路，衰减末回调尾 Side 短标记，静默超尾后切回；快捷路径命中后旧标记残差应 <1e−6。与无标记、持续推进、reset、新标记对比，分离分频、卷积、块掩码与整链旁路。
- 各目标独立两次，含正对照；双路全段查有限、哨兵、首差、峰值。未命中或对照失败不判通过。不能推断听感、真实文件与硬件、未接入的整图或修复策略。
