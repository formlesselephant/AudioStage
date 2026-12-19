# AS-039-VAL-003 r1 · RT 退役与 AU 回调

**E3：两种非等长请求复现反例。** 分拉第二段重复；超当前块借址返回旧尾，拷贝补零。等长对照正确。给定握手下未复现提前析构、旧任务覆盖新代或连续错误输出失控。不是产品通过，也没有证据证明真实插件使用这些请求。

## 身份、隔离和复核入口

独立新会话，已知[任务书](../BRIEF.md)假设；先在[状态](STATUS.md)冻结期望，再检索点名测试声明。固定 C=`0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，development/v3.9.0；commit、三对象、源码模板 3.8.0 / 1 及限定路径差异按共同规则核对无异常。未核制品。用户确认 B 空闲、无其他重载并批准双槽；本项仅 B 串行，每组各一次编译、一次运行，无重试。R=`/private/tmp/AS-039-VAL-003-r1-44316a7`，下文 L、P 分别为 `lifetime/out/events.txt`、`pull/out/events.txt` 的一基行号。样本和首差按每耳零基，-1 表示无差。

按[执行合同](../../VAL_EXECUTION.md)原命令，依次 G=lifetime、pull，D=R/G。xcrun 选 macosx SDK，env -i，独立 home/tmp/cache，swiftc -parse-as-library -swift-version 6 -O -j 1，arm64-apple-macosx26.0，三源顺序 UnderTest、Fakes、Probe；各自 nm -u、otool -L 后才以清空环境和严格两参 G、D/state 执行 D/out/probe，stdout 独占写到 D/out/events.txt。两组均仅切片 2212/2256/2258 未使用绑定或未变变量警告。CoreAudio 符号为内存 ABL 分配和访问；Swift 弱链接 MIDI、IOKit、XPC 等无对应业务调用，锁/信号量、时钟、数学、错误描述、打印、异步入口及退出可解释；无 HAL、AU 实例、配置、文件业务或子进程入口。state 均空。不是以替换 HOME 证明隔离。

### E2 切片与重建

从 C 的 Sources/AudioStage/Audio 逐文件 git show，二次 cmp。两组 UnderTest 按以下顺序取闭区间并补闭括号：RenderLifetime、PartitionSchedule、LookaheadPeakLimiter 全文；AUOutputSafety 1–8、14–71；TapInputLayout 1–50；RealtimeRenderEngine 1–823、846–1684、1861–1895、2026–2068、2088–2520；PipelineHardware 1–14；AudioPipelineCoordinator 1–24、27–52、114、117–120、138–233、270–369、505–513、524–528、546–551。原始八文件及三源摘要见[状态](STATUS.md#sha-256)。

去掉真 AU 扩展、注册、布局解析、默认 HAL；显式传内存设备，默认设备回落、非立体声、卷积与空间工厂遇到即停。AUAudioUnit 参数换 FakeUnit，allocated=true；原 owner 存储、gate、slot、revision、失败判断、processIO、pull、保护与限幅未改。暴露 events、只读 closed 位和平面地址相等检查；5/1 ms sleep 换记录毫秒、取出并清空一次性 hook、调用后 Task.yield。假硬件 prepare 要求未注册且排空，configureSchedule(512) 后注册；start 要求已注册；pause 仅指定情景抛 invalidPropertyData；unregister 清注册；销毁无 IO。事件入内存队列，主执行器手动投递。未新增 unchecked。

每序列新建引擎、硬件和协调器，off 立体声、96 kHz、Wet、单位增益，停机装 block，显式 start。交错双耳 Float32，输入输出各 `2*n+2`，首尾哨兵 7，ABL 指向第 1 元素，字节 8*n；`Task.detached` 内断言非主队列，`e.processIO(inNow:&stamp,inInputData:x,outOutputData:y,session:e.gate.session)`，核 noErr 和哨兵。恒值场景输入 .625，暖机 12×512，逐块查有限与幅度，取末块为基线。下列为最小重建片段，不是替代生产判定的模型。

## L · 给定条件未复现

```swift
// FakeUnit 保存 block 和外部原子计数器，deinit 仅计数；Witness.unit 为 weak。
let block: AURenderBlock = { _,_,n,_,out,_ in
    b.hold() // armed.exchange(false) 时 signal(arrived)，限等 release 5s，记录超时，再 signal(left)
    fill(out, Int(n), 0.25, -0.125); return noErr
}
// 非内联 attach 内创建临时 unit，登记弱引用并 setAURenderBlockWhileStopped，返回后不留驱动强引用。
// 暖机后 arm；reader = Task.detached { render(e) }；限等 arrived 2s。
// 三个新初态分别执行 pause 抛错 + stop、await setAURenderBlockSmooth(nil)、detachAU。
// 取弱存活和计数，signal(release)，限等 left 2s，await reader.value，再 stop、detachAU。
```

block 只捕获独立屏障；事件观察者弱持 renderer，reader 只持 renderer，非内联 census 不带出弱加载临时值，defer 只收 ABL/PCM；最后延长协调器而非 owner 的寿命。L1 无宿主对象弱空、析构 1；L7–13 正常排空后解绑前活 0、后死 1。独立 slot 对照 L3–6，目标 L25–28、85–88：enter 后读非零 active 地址，不解引用，publish(nil) 成功，在途 collect 两次均拒绝、活 0，leave/close 后 collect 成功、死 1。slot 不冒充 AU owner 的持有链。

| 场景 | L 行 | 两次目标观测 |
|---|---|---|
| pause 失败 | 29–42、89–102 | stop=false，关门未排空，仍注册 |
| 排空超时 | 43–56、103–116 | commit=false，18×5+25×1=115 虚拟 ms，返回时门重开、未排空 |
| 在途解绑 | 57–70、117–130 | detach=false，关门未排空，仍注册 |

6/6 到达和放行回执齐、屏障未超时；在途均活且析构 0，放行后 stop 成功、关门且排空，解绑前仍活，解绑成功后均弱空且析构恰 1。持有块共 6×512×2 样本，左右峰 .25/.125，误差 0。上述 115 是控制等待消费量，不是实测耗时。

旧任务用 `setAURenderBlockSmooth`，候选 (.375,−.25)，ifCurrent 计 body 次数并返回 true。原协调器 287–325 在捕获 version 后第一次 5 ms 等待触发 hook。对照 L14–23 不重启，关门排空时 body 1、提交成功；L22 的 new 未创建，计数 0 不是泄漏。目标 L71–83、131–143：捕获 revision/session 1，hook 内 stop 关门排空，旧活 0，停机替换为 (−.1875,.3125) 后旧死 1，start 后 3/3 门开，回到旧任务两次均 body 0、commit=false。新稳定块 2×512×2，峰 .1875/.3125，最大误差 0 <1e−5，清理后新旧各析构 1。仅首次等待交错，非所有取消或并发顺序。

## P · 连续故障给定条件未复现

正常 block 写 (.25,.25)；目标连续四块返回 −1，再四块写 (−.125,−.375)。独立参考：令每阶段帧号 i，k=i−191；错误为 `.25*clamp((95-k)/96,0,1)`，恢复为新特征乘 `clamp((k+1)/480,0,1)`。逐样本曲线容差 1e−6，静音与峰值另作严格比较。E2 对照 AUOutputSafety 25–29、46–70 和 LookaheadPeakLimiter 82–87、197–213。

P1–29 正常 8 块两耳 .25；P46–90、157–201 两轮基线均 .25，调用 12→20，错误四块 fault=true，恢复四块 false。错误 8192 样本均有限，首块峰 .25，超限 0；从帧 287 起每轮每耳 1761 帧，合计 7044 样本精确零。恢复 8192 样本有限，峰 .125/.375，正残留 0，曲线最大误差 2.9802322e−8，无超差。所有中间块均计入，哨兵完好。

## P · 分拉与超当前块复现

```swift
func sample(_ i:Int,_ ch:Int,_ base:Int) -> Float { Float(base+i+1+1024*ch)/8192 }
// processIO 的假 block 内，双单声道 ABL；拷贝每平面 n+2，头尾哨兵 9，借址 mData=nil。
var t = time.pointee; t.mSampleTime += Double(offset)
let status = pull(&flags,&t,AUAudioFrameCount(n),0,abl.unsafeMutablePointer)
// 仅成功且 2 平面、各 1 声道、4*n 字节并确认地址与容量后当场读；随后假输出双 .25。
```

512 输入 base=0；分拉同回调 `(offset,n)=(0,256),(256,256)`；跨块先 512 等长，再 128 输入 base=2048、请求 256。借址只认本引擎对应 spatial 平面，原件 55、291–300、353–371 证明各已初始化 8192 帧，未越过分配或跨回调持针。18/18 请求均 status 0、双平面，6 次每平面 2048 字节、12 次 1024 字节。比较对象是返回给假 AU 的输入，不是最终扬声器输出。

| 场景 | P 行 | 每耳结果 |
|---|---|---|
| 等长 512 | 30–45，另见跨块首拉 | 两种方式均全对，含预置共 6×512 帧/耳 |
| 分拉拷贝 | 91–105、202–216 | 两次首段正确，次段均首差 0，256/256 错 |
| 分拉借址 | 124–138、235–249 | 同上；两种方式次段与首段逐帧完全相同 |
| 128 请求 256，拷贝 | 106–123、217–234 | 两次前 128 正确，尾 128 精确零，与旧尾全异 |
| 128 请求 256，借址 | 139–156、250–267 | 两次首差 128，各 128/256 错，尾部与上块索引 128…255 完全相同 |

分拉次段左右峰 .03125/.15625，按时间偏移最大误差均 .03125；借址超请求全段峰 .265625/.390625，旧尾峰 .03125/.15625。均有限、哨兵完好。E2 原件 1107–1142、2184–2211：时间戳未用于源偏移，拷贝只取 available 后补零，借址按 requested 报长度却直接给源首址。等长单拉是本轮正常合同；分拉连续性、超当前块拒绝或补零为额外假设，未证真实第三方必须遵循或会发出这些请求。反例证明样本重复与旧尾可见，不证明分配越界、真实播放或跨回调所有权。

## 冻结与未覆盖

SHA-256，依次为 probe、events.txt：

- L `82f391048e96e725896e67653d497c9f845962528c79437f10be030bf827d637` / `62715154aa73a789218d0fe9fb074852ba32819b2b26e90c2b789ed6e7a51fb3`，143 行。
- P `987b20ead6f21927f44d6dbeb8ef4087eaafea703f2c36f505b293679c919944` / `2afd14efe1a4dd098bbb704b1dd4c2ad1259451effc618aa81e41ef0552b6f71`，267 行。

无法验证真实 HAL、AU、事件调度、RT 性能、普遍内存安全或所有竞争；新代精确 PCM 比较限暖机末块，非整个启动包络。无设备或配置操作，无生产或索引改动。两组前台已退出，任务、屏障均收尾，B 已释放；保留 R 至负责人验收后另行确认。

FROZEN AS-039-VAL-003 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
