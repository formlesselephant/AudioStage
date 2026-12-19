# AS-039-DEV-005 r1 · P05 Match 测量失效

E3 本轮隔离合成红测：两种边界后没有新的有效 Wet，finish 仍给出旧值。合同假设新票和停机换率均终止旧窗；不等于宿主已写档。已知输入为委托、BRIEF 和 G0 规则，预期先于既测登记。

D development/v3.9.0 HEAD fa9fa8af718b00706e61bdc0cebe0b7075e5dd56，限定路径相对 C、索引和工作区无差异。W AudioStage-g0-005，rc3/g0-005，HEAD 精确 C（末行），同库首次干净。Sources、Tests、Info.plist 三对象与合同及 0a0d070 一致。W diff --check HEAD 无输出，status 唯一新增未跟踪 Tests/AudioStageTests/MatchInvalidationTests.swift，已复读。无生产修改或提交。

## 实验

MatchInvalidationTests.matchRejectsPriorVolumeAndRateWindows()，MainActor 串行，共 8 个独立原引擎。无 IOProc、监听、硬件、真实 AU、宿主、存储或默认管线。栈 ABL 只在数组借用期内同步 processIO；私有假块拉取两平面并按幅值缩放。每例先确认票 2 的静音首块和授权，读回 96 kHz；空窗 8/8 拒绝。每个有效窗外暖机 10×512 帧，超过 45 ms 淡入和 191 帧延迟；begin 后仅 512 帧，即双耳 1024 个样本，逐值核输出与无故障。样本数为构造和输出核验，不声称读取内部计数。

正对照先行：L/R 为 0.5/−0.25，Wet ×0.5；同引擎再开新窗 0.125/−0.0625，Wet ×0.25。独算两耳 RMS 比及绝对最大峰转 dB，期望分别 −6.02060/−12.04120 和 −12.04120/−30.10300，误差 <0.0001 dB。两组均 2/2 通过，重复 finish 均拒绝；另两实例有效块后显式取消 2/2 拒绝。

| 目标 | 触发及反证 | 期望与实测 |
|---|---|---|
| 新票 L111:17 | arm 4 后不能提前授权；唯一首信号块全零，finish 后旧票 2 失败、4 仅成功一次 | 应 nil；2/2 返回 gainDeltaDB −6.0206003、rawWetPeakDB −12.041201 |
| 换率 L125:17 | 不另挂票；close、停用、确认 drained、结清 reset、推进 session、取消交叉淡化、setSampleRate，读回不同 session 和 48 kHz，未再送块 | 应 nil；2/2 返回同一对旧值 |

E2 对照 Sources/AudioStage/Audio：RealtimeRenderEngine.swift:532–555 的 finish 只消费活动标志并检查读数；1552–1564 发布有效块，171–174 挂票、946–965 静音早退，均未经过 1395 的无效 Wet 取消。722 起换率未清测量。AudioPipelineCoordinator.swift:148–166、222 为停机换率顺序，85–87 直接转发。换率组证明整个边界，未把停机与换率各自的因果拆开。引擎可表达拒绝；若生命周期由协调器负责，应在换票和停机重配前作废当前测量，另验转发边界。

## 复验和资源

用户确认 A/B 无异常且无其他重载，准第三槽 C。W 下 B=.build/g0，首次无 .build 和 .swiftpm，私有根及八个子目录核 0700、本人所有。CLT、TestingMacros 在位，包无外部依赖；点名套件发现不启动业务。按 ../../RC3_G0.md 计算许可原命令，W 用核准绝对路径，B="$W/.build/g0"，SUITE=MatchInvalidationTests，SDK 由 xcrun 获取；env -i 隔离 HOME、TMPDIR、模块及 SwiftPM 四路径，swift test -c release -j 1 --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" 加合同插件及 SDK 参数。仅 run-1，构建完成，退出码 1，1 suite / 1 test / 4 issues，仅上表目标，未重试。前台已退出，无后台工作，C 已释放。保留 W/B；回退即不集成该未跟踪文件。复验用独立干净 C 与同一测试，勿覆盖原证据。

- 测试 SHA-256 e312234bf849e653e3492f8e3c0a0a7914ed4cd2c758d206057817946e269c5f
- B/evidence/run-1.log SHA-256 c80573da4a44d11e7c298866f27d7eee52665a85d1a1c361f4f5c05ef5d4eccd

## 未运行的宿主接缝建议

App/AppController.swift:432–460、404–409、418–429、498–502、2104–2107。抽出 MainActor Match 控制器，注入手动时钟、可控测量端、当前档案与增益版本、内存写入记录器。启动捕获任务代次、档案、票、率和增益版本。以下仅为后续验收设计：

1. 3499 ms 断言零写，切档后推进到 3500 ms，旧结果不得写任一档；同档对照只写一次。另在到期后提交前换档再核。
2. 假发布端首字段后以显式屏障暂停，触发 finish 或换代，再释放余字段；只接受同代完整快照，否则拒绝。要证明真实字段一致性需另测独立发布组件，假端不能证明 RT 原子顺序，不加 RT hook。
3. A 取消回调延后到 B begin 后释放，旧 catch 不得取消 B 或清其 UI。分别在测量中插入 Guard 降增益和手调，两种先后顺序记录版本与写入，旧 Match 不覆盖新值，晚到 Guard 不消费旧版本额度。

未测宿主计时、档案持久化、并发交错、真实设备或全套；不作产品验收。
FROZEN AS-039-DEV-005 r1 d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147
