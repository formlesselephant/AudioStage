# AS-039-VAL-006 r1 · Match 与 Guard 增益归属

**E3 隔离合成，复现增益归属错误和统计撕裂，不是产品通过。** 独立新会话，已知假设，先冻结[预期](STATUS.md)，未读既有测试。固定 C=`0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，开发树 development/v3.9.0，三对象及 3.8.0 / 1 模板符合共同规则。无真机、放音、配置或生产改动。

## 证据索引与口径

R=`/private/tmp/AS-039-VAL-006-r1-44316a7`；M、G 分别指 `match/out/events.txt`、`guard/out/events.txt`。各一次前台运行，每个序列新建控制器、原子、字典和队列，组内独立两轮。M 17×2=34，G 25×2=50；下表首轮行号，**第二轮 M 加 372、G 加 390**，除轮次标头逐行相同。每行所述场景各 2/2 到达，非发生率。无无效或超时样本。旧写判据：干预完成后，偏好、线性目标、当前档案均不应被旧请求写入，即使终值恢复也算失败。下文一次三写指 `AudioStage.outputGainDBV2`、原子目标、`AudioStage.deviceProfilesV2` 依次各一次。实际指设定的线性值，非扬声器输出；档案为原 JSON 编解码经内存字典回读。

## Match

起点 A，B 预存 0，除 Guard 外 A 为 0 dB。同窗 −6 dB 应补 +6，峰 −5 dBFS 到 −3.5 仅余 1.5。虚拟 0 注册，3499 干预并分段清计数，3500 唤醒；重启新窗 6999 唤醒。42 次注册与 42 次唤醒对应，非真实时间测量。

| M 行 | 观测及裁定 |
|---|---|
| 1–36 | 同窗 +6、限峰 +1.5，均三写，正对照成立。 |
| 37–56、57–80 | **复现跨档写入**。分别给定统计、用原累积首块。切 B 时正常应用 0，3499 仍待首信号，B 无块；3500 各多一次三写，线性 1→1.9952624，偏好及 B 档 0→+6，A 档仍 0。见 50–56、74–80。 |
| 81–102、117–134、149–170 | **复现旧结果覆盖**：手调 −2→+4；给定 96→48 kHz reset 待信号 0→+6；Guard 先将 +4→+2.5，旧 Match 再写 +8.5，线性 2.660725。各多一次三写。 |
| 103–116、135–148、171–184 | 旁路、AU 故障且经过无效 Wet 判定、显式取消：到期各零写，给定条件未复现。仅设故障而无回调未验证。 |
| 185–213、214–235 | **复现旧取消使新窗失效**：连续两次或一次重启，新窗已有完整首块，旧任务 catch 晚到，active true→false，最新任务未取消但 6999 无写；非旧任务直接增益写。对照 236–257 同块可用。 |
| 236–257、258–283 | 首块、完整两块分别 +6、+2.9，均三写。 |
| 284–314 | **复现混合快照被接受**。303 到达，304/308 读到累计 Dry 与首块 Wet、峰，312 已三写 +11.5，线性 3.758374；313 释放，314 字段完整但增益未恢复。第二轮 675–686。 |
| 315–341、342–372 | 失效后旧发布完成但无增益写。重启清零后旧写端回填 Wet 和峰，367 为 `[0,0.22405358,0.36]`，复现旧字段残留；随后旧取消失效新窗，未见增益写，不能据此证明无晚取消时一定拒绝。 |

独立参考：96 kHz、每块 512 帧，Dry L/R、Wet L/R 依次为 `[.20,−.12,.10,−.06]` 和 `[.48,−.32,.36,−.24]`，逐帧交替反号。104 条通道记录均 512 个有限样本、首差 nil、尾哨兵 99，绝对峰为各自幅值；系不可变输入，非完整渲染输出测试。按两耳和各块等权平方均值开根，首块三元组 `(0.16492422,0.08246211,0.10)`，两块 `(0.31112698,0.22405358,0.36)`。独立补偿 `20 log10(Dry/Wet)`，受峰余量约束、取 0.1 dB。混合 `(0.31112698,0.08246211,0.10)` 不属于任一完整快照，应拒绝；其 +11.5 比完整两块高 8.6 dB。直接注入为 `(0.15,0.15×10^−0.3,0.1)`，首块实际差约 −6.021，不混称精确 −6。

## Guard

A +4，B +3，无 Match 窗口；按队列顺序区分事件产生、手调和消费，非墙钟延迟。独立对照：1.7 dB 取不超过它的半分贝步长 1.5，应到 +2.5；旧事件不得再扣新意图。

| G 行 | 观测及裁定 |
|---|---|
| 1–16、122–138 | 直接注入 1.7，+4→+2.5，线性 1.3335215，一次三写；再次消费零写。 |
| 17–121 | 增益 0/−2、禁用、旁路、故障、停止、excess 0/−1，消费均零写，未复现误扣。 |
| 139–179 | **复现延迟误扣**：先手调 +5，154 线性 1.7782794；旧通知再三写至 +3.5，158 线性 1.4962356。反序先扣至 +2.5 后手调，最终 +5。 |
| 180–243 | 切档含 reset、同档 reset 之后才消费，分别保持 B +3、A +4，无额外写。先消费则 A +2.5，切 B +3 或重置后 A +2.5，无回升。未覆盖切档与 reset 之间投递。 |
| 244–296 | 给定稳定 Wet 且 limiter 最小增益 0.7328245，**原触发判定**发一次并消费到 +2.5；阈值相等 0.84139514 不发。冷却 96000×0.6=57600 帧，第 112 块余 256，第 113 块第二次发出。两通知积压后合计仅一次三写，294–295 为累计计数。 |
| 297–336 | unitFailed、禁用、旁路均未发，无写；是负对照，不当作消费成功。 |
| 337–358 | **原触发判定→受控队列→原消费同链复现**：348 已发，353 手调 +5，357 又三写至 +3.5，A 档同步，B 不变。第二轮 738、743、747。 |
| 359–390 | 原判定已发，切 B 并 reset 或同档 reset 后再消费均零写，未复现错档。 |

## 重建切片、差异与限度

按[执行合同](../../VAL_EXECUTION.md)逐文件 `git show C:Sources/AudioStage/<路径>.swift`、同对象 `cmp`，原件摘要见状态。以下为 `UnderTest.swift` 拼接顺序及原行号；两组相同，去 private、加容器与只读输出，不重写判定。

1. `Persistence/PreferencesStore` 3–7、72–128、131–158、162、175、195–197、207–218、524–562、573–620。仅内存 `[String:Any]` 实现 object/float/bool/stringArray/data/set，记录每次 set；无关空间参数用普通值，假插件同 ID `same`，启用 A/B，先存 B，再连接 A、选择初值并 reset。
2. `Audio/RealtimeRenderEngine` E34–37、81、102、104–105、192–193、208–210、427–430、433–447、501–505、532–555 放入测量值与共享 Sendable 原子 Bank；E344–347、869、1520–1567 为单写端，指针换不可变数组，固定稳态，E1562 后加屏障。E543–545 后只读打印。UI 遥测不进入。
3. `Audio/AudioPipelineCoordinator` 54–57、74–77、79、85–88 转发；E67、77–78、87–89、301、313、315、323、330–334、622–630、724、734–735、740、748、759–760 及协调器 223 组成给定 reset/fade；E869、973、978、1384–1412 为触发段。共享原子加所属对象前缀。给定无混合、无等待 AU、无多声道折叠、无剪裁标志、稳态 wetProgress=1，旁路给定 targetWet=0，否则 1。未用 limiter 分支不可调用。events.post 改内存 FIFO，消费调用原 handler。E740 清 pending，故 reset 是重要反证条件。
4. `App/AppController` 47–48、404–461、552–627、1949–1964、2104–2107。只切出相关方法；假设备解析、无 UI/音量/插件 IO，reconnect 到应用档案为止，另接上述 reset。原 Task 保留，sleep 换虚拟注册，按 ID 恢复 continuation 后 checkCancellation，允许延迟交付取消。E1562–1564 分三次发布，E542–550 分读；App 442–456 取消或完成时使用当下管线和偏好；418–429 按消费时增益扣减。这些是 E2 解释，不外推真机概率。

最小驱动片段，按上述容器名，辅助 `observe` 读 UID、时钟序号、待信号、原子、偏好、两档与写序；`clear` 仅清计数。各场景两次独立构造，入口严格匹配 `[G,R/G/state]`。

```swift
let c = Controller(); c.seed(0); c.clear(); c.matchDryLevel()
let job = c.loudnessMatchTask!, t = c.clock, b = c.pipeline.renderEngine
guard await t.armed(1) else { await abort(t,[job]); return }
Writer(b).block(PCM(false)) // 或按上文将三值 bitPattern 逐个 relaxed store
 t.now = 3499; c.switchB(); c.observe("3499"); c.clear()
 t.now = 3500; t.release(1); await job.value; c.observe("deadline")
// switchB: fake UID=B; reconnectPipeline(waitForSignalOnFadeIn:true);
// pipeline.reset(96000,waitForSignalOnFadeIn:true)。不送 B 块。
```

屏障变体替换单块和切档：`DispatchQueue.global().async { let w=Writer(b); w.block(PCM(false)); w.block(PCM(true),gate); gate.done.signal() }`。首字段后 `arrived.signal()` 等 `resume`；主端收到 arrived，再在到期完成后或取消/重启后发 resume，等 done。各信号等待 2 秒上限，主端经 Dispatch + checked continuation 回执，超时释放并终止，不轮询。重启用原 `matchDryLevel()`，保留旧 job 先放旧取消再放新到期。Guard 独立 `c.seed(4,b:3); c.clear(); c.pipeline.trigger(powf(10,-2.7/20)); c.selectOutputGainDB(5); c.clear(); c.deliver()`；直接注入改为 `c.injectGuard(1.7)`，即 pending 存位型并排队。未测真实 limiter 产生该统计、真实通知调度、硬件重连全链、自然竞争频率或持久化政策，D4 留决策。无真实 AU、设备、素材或 defaults。

## 执行与指纹

按合同原命令 `xcrun` 取 SDK，组内 `env -i` 独立 home/tmp/cache，`swiftc -parse-as-library -swift-version 6 -O -j 1` 目标 arm64-apple-macosx26.0，三源到 out/probe。Match 首编异步上下文直接 wait 被拒，改上述回执，诊断位置见状态；两组仅余未用 invFrames/blockSec 警告。Guard 初次工具确认超时未执行，经用户解除和重新核权后编译。分别核 `nm -u`、`otool -L`，Foundation JSON、Swift/ObjC、Dispatch、数学与运行时；IOKit/XPC 仅弱覆盖层强制加载标记，未见真实业务 IO。各组一次 `out/probe G D/state`，stdout 到各自新建 events。无重跑、无真实配置访问。SHA-256：

```text
8d88ccd6f8afb6fc539419e11238bdbf9dbc985106f1e1a956c4048a41fd16df  both UnderTest.swift
474e5fd4e29a4d3bb66aa645a5e826ca132ea6cc9af47aaf8c4190345621c122  both Fakes.swift
64244004603ebbd1ebc7e77389ea92f8778f488fc5881999443e6eb117e5066e  M Probe.swift
048ee471be10ef773e7e72e69201eaca5ece432c4856622da70f06e0a833b360  M probe
daa5d52e355a6722edbf176423cab171261cc86e6021ec81d00116d92814f925  M events
28232ae22c8927898d7fb00897a1110335b689de9697c0050af85b9fc7ae2a02  G Probe.swift
a698811944e33b92cbe9048bf23d4bd6c9edf8c345eb9a5283cc7164813f7fe9  G probe
1f045f5fc0fd16ce44132662aebc0a4278db89c11c91b7c12c7c31c2b37fdf98  G events
```

限定 Git 差异为空。两组 state 空，6/6 屏障到达且释放，前台结束；A 槽已释放，R 留待负责人确认，不自动接力。

FROZEN AS-039-VAL-006 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
