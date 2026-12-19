# AS-039-VAL-007 / r1 · DSP 时间轴与空间历史

**Ready，未委托。** [共同规则](../VALIDATION_RULES.md)与[执行合同](../VAL_EXECUTION.md)均必读。A 槽，`R=/private/tmp/AS-039-VAL-007-r1-44316a7`，G=`timeline`、`spatial`。原 V3 其余项。全内存，state 无业务 IO。

- 可导出 RENDER、`Audio/{BRIRLibrary,MIMOConvolverEngine,Discrete71HRTFEngine}`、`Persistence/PreferencesStore`（仅类型）。参考 `PartitionTimelineTests.swift`、`BRIRBoundaryTests.swift`、`BypassHistoryTests.swift`、`AudioStageTests.swift`。用同采样率的合成浮点通道替代 AVAudioFile 读出和目录发现，禁真实文件、转换器、其他插件和设备。保留原格式检查、映射、处理、加载决定和引擎调用。仅直调引擎不能证明整图，跳过加载不能证明接收策略。
- `timeline`：176400/300 独立枚举 128 个累计分区余数，最大 508；不能调用生产 delay 生成期望。单位 IR 双路非周期输入、Double 直接卷积参考，错位 0 帧、最大误差 <2e−6。同延迟相同引擎交叉淡化检查整段。另核 96k/300 带房图内 D508+L191，分列调度、IR、AU、limiter 与 Dry。次要：整数、半样本与近整数中置移位按独立实值共轭参考比较，报告 Nyquist 约定、交替残差、DC 与 FFT 长度，不裁定听感。
- `spatial`：22 通道缺 C、4 通道缺右与各自完整对照，固定分支、清历史、逐声道脉冲，记录加载和最终 ABL。关键输入静默丢失为反例，处置另决。48k 普通 Surround 4.0 稳态切 Nearfield，同一可辨后路 IR、调度延迟和反相序列，对照 8192 与 16×512。独立逐样本增益和直接卷积，扣共同延迟；差 >2e−6 定位首差及参考误差，区分 FFT 舍入与整路漏喂。
- `spatial` 独立初态：96k/512、Focus 关、同图不旁路，预热 Surround 4.0，切 Nearfield，在衰减结束所在回调末注入短 Side 标记，零输入超过所有尾长再切回。证明到达快捷分支，区分分频器和卷积尾；对照无标记、持续推进参考、显式 reset、新标记正对照。隔离短 IR 下旧标记残差应 <1e−6。与整块掩码、整链 Bypass 分列。
