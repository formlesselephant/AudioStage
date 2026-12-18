# v3.9.0 Alpha 3.1 · S4.3 工程验收

生产 `6ee81f9`，基线 Alpha 2 `122c989`。参见 [五组离线对照](research/alpha30/README.md)、[生产回归](../../../Tests/AudioStageTests/FinalOutputTests.swift)。不以候选打包代替安装或真机验收。

## 边界

- B+：Atmos 输入不随单曲切拓扑。35 ms 混合后、主包络前只过一只连续的立体声联动 −1 dBFS Sample Peak limiter，实际延迟 N−1，96 kHz 为 191 帧。Dry 保持原下混权重、不含 LFE；跨路径释放可能暂时压低 Wet。不保证 True Peak、响度或声压。原生 Stereo 稳定旁路范围内不新增延迟，超满幅按两声道峰值同比例缩回 1；源非有限及绝对值大于 1e12 的异常样本在信号判断和 DSP 前清零。极端后备联动修正到目标，非日常第二级限幅。
- Dry、混合及故障不做 Wet 增益归因；共享释放未结束时，持续 Wet 过载按当前 Wet 峰值限制可归因 GR。无效窗口取消 Match。Monitor 计入 Atmos Dry 延迟和 GR。完整 Match 会话绑定仍归 S5。
- AU 预清零，检查宿主平面身份、数量、长度、声道和有限值。失败从最后有效样本对约 1 ms 淡至静音，恢复约 5 ms 淡入；稳定旁路丢弃淡出记忆。谎报完整的短写无法可靠识别，但不泄漏旧值；不防插件自身越界、崩溃或阻塞。蓝图外的插件状态与预设迁移留 S5。内建离散 mixer 失效保留前方、中置和滤波 LFE，折入侧后和高度；整台离散渲染器缺失则采用安全立体声折叠，不补原始 LFE。降级不等价于正常空间化。

## L1 · 静默工程证据

- 初版九项红测 39 处问题；另复现 AU 旁路前样本回带、持续 Wet 过载 Guard 被屏蔽、Match 跨旁路提交。最终 Release / ASan / TSan 各 97/97，14 suites；Surround 24/24，staging 4/4，diff 检查通过。Swift 6.4.2，macOS 27.2.1，arm64，minos 26.0 / SDK 27.2；26.5 SDK typecheck 通过，未上 26 真机。
- 六档 44.1–192 kHz，隔离副本禁用内建 mixer 创建并重跑 Study 非计时部分。Atmos 峰值由 4.1213202 降至最高 0.89125097，随机反切同上，非有限输出 0；96 kHz 250 Hz 过渡中点 Atmos +0.00037 dB，原生 Stereo 仍 −19.70 dB。假 AU 错误稳态和两类短写尾部 0，恢复 0.25；失效 mixer 的侧和高度 0.25 脉冲分别 0.176777 / 0.125。合成 Wet 与 Alpha 2 逐字节一致。不是实际 ZL EQ 或故障听感验收。
- 九套隔离 BRIR 的既有 PCM 向量三轮均与 Alpha 2 相同：13,120,480 bytes，SHA-256 `8818e7699a23e5d51024af41ec31fab044d6c24254831cab7e3125fbd9a35d4c`。不包含预期改变的旁路和故障样本。
- WMO IR 静态调用点：processIO semaphore_signal 4→5，Swift retain/release 各 2、bridge 各 1 不变；renderMultichannelChain 增一个状态通知点，仍有 ARC。processExactBlock 和 processSample 未见上述调用。不是全链零 ARC 声明。
- Cinema Hall/Wide 500 ms，16ch 前 12 路，无真实 AU，最终三轮串行 0/3210 超预算，192 双链 0/510。下列为每列三轮最大值，单位 µs。Alpha 2 首轮 192 双链 1/170 仍保留观察。非整机功耗、HAL 或耐久保证。

| 速率 / 帧 | 稳态 中位/P95/P99/最大 | Monitor | 双链 |
|---|---|---|---|
| 48/256 | 101/106/119/124 | 101/109/119/121 | 191/198/222/222 |
| 96/512 | 213/223/237/240 | 217/227/234/245 | 408/432/443/443 |
| 192/512 | 388/407/415/422 | 391/411/421/436 | 754/789/813/823 |

## 交付准备

主工作区 `build/`，两包独立解包、diff 和验签通过。候选 ad-hoc，未公证、未发布。

- `candidates/AudioStage-v3.9.0-alpha3.1-arm64.zip`，390.0.3，SHA-256 `8b9961b6b56fa5d8cf176c9ce22b0bf1328e71d365bb564dcecdc520e26f65ce`，可执行 `e87162f39cd01d89f36e83345685041024e7e286ffacbbb6c20f9bcc05a86763`。
- 实际安装备份 `backups/AudioStage-v3.9.0-390.0.2-before-390alpha31.zip`，SHA-256 `62ecc1a7ac5e23bbbb48b6719b718088999c9741551dd20b132843a0178d0fd5`，可执行 `949a8dad0053071fe1af0712e14a316a24d94894af2cc64563885c76abb6bcfc`。
- 安装前复查活动输出，授权后正常退出、确认默认恢复、原子交换、启动核验。日常低音量体验即可，不播放危险向量。FIFO、LFE 时间轴、卷积旧尾音、原生 Stereo 转场留 Alpha 4；未调整 Center Focus。
