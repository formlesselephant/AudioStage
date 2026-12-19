# AS-039-VAL-004 r1 · BRIR 请求与实际提交

**E3，本轮隔离合成，非产品通过。** 对象 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`。独立新会话，已知假设，未看现有测试或其他成果。预期在导出前冻结于 [STATUS](STATUS.md)。所有次数均为构造样本，不是发生概率。R=`/private/tmp/AS-039-VAL-004-r1-44316a7`。下文 Q、P 分别为 R 下 requests、preview 的 `out/events.txt`，行号从 1 起。两组各只执行一次，进程内每例两次全新初态。

## 请求与提交

Q 1–689 为第一次；第二次 690–1378，**表中每个区间两端加 689 即第二次**，并发日志区间内顺序可变。每轮 14 个请求序列及 4 个别名序列。96 kHz，近场，非旁路，Music 活动，双链时 Atmos 配置开启但非当前活动渲染链。初始 A、control、Auto=true；实际值从 RenderSlot.current 读，并核与协调器持有者是否同一对象，非用偏好替代。展示仅采原模型中两组文件名和显示名。

|Q 第一轮|输入、对照及结果（各 2/2）|
|---|---|
|1–38、39–67、110–158|A→B 到 B；B 加载已到、未发布时回 A，取消后仍 A；B 完成后回 A 再提交 A。给定条件未复现反选失效。|
|68–109|**复现**：淡化中回 A，偏好及模型 A，实际 B。84–93 候选 B 已挂、当前 A，反选未新建 A；94–103 完成回执、提交 B、旧拥有者钉住、读者退出才回收，外任务已取消；104–109 最终不一致。第二轮见 773–798。不是提前释放 B 导致。|
|159–212、213–251|单独不给完成回执，走满 18 个虚拟 5 ms 步仍提交 B，197–205 后退役；这是被测循环耗尽，不是夹具超时。另在首步注入换代，237–241 停止排空清候选，旧任务无平滑提交；242–251 停态按偏好重建 B。未测真实重连。|
|252–306|**复现**：双链关 Auto，阻住批次第一份加载，单改 Music 为 tight 再释放。268–273 到达/释放，297 批次取消，298–303 Music=tight/false，Atmos=control/**true**，偏好 false。第二轮 987–992。|
|307–364、365–405|先等批次完成再改 Music，两链均 false，未复现；反向只改 Atmos，Music=control/**true**，Atmos=tight/false，复现另一链遗漏。不是旧批次覆盖新提交。|
|406–456|同键双目标批次：1 个 detached、峰 1，2 个加载、2 个提交、0 废弃（另有初态同步加载 1 次）。两引擎非同一对象；四组双链各两轮共 8/8 依次送 64 帧，FIFO 从 0/0 到 64/0 再 64/64，未见共用该段历史。|
|457–477、478–501、502–524|缺文件清偏好、引擎和模型，无显式错误；构造 nil、抛错均无实际引擎，有错误但偏好与展示文件名仍为请求项。未见失败引擎被提交为成功；展示文件名不能证明生效，无法判定真实 UI 是否暗示成功。|
|525–584|B、C、D 三次异键分别确认进入后统一放行。每轮 detached 启动 3、峰 3、取消并废弃 2、仅 D 提交 1，余 0；含启动 A 的 loader 共 4、峰 3。第二轮 1214–1273。复现并存，不能据此推断线程数、持续增长或泄漏。|

**别名**：原偏好 `Music - Dry Reference.wav`，新名 `Reference - Dry.wav`。四份独立内存目录集合，各连续三次调用停态准备并刷新模型，共 24 次；未在磁盘建文件。Q 585–609 仅旧、643–667 两者均存在：各轮均取旧，加载 1 次，展示 Dry Reference；668–689 均无：清空且加载 0 次。**仅新复现**（610–642、1299–1331）：6/6 次实际新、偏好旧、模型空，每轮重载 3 次。验证的是查找与判重，非文件系统、迁移或真实 UI。

**E2 解释及可推翻条件**：AppController 785–820 先取消、按当前键提前返回；AudioPipelineCoordinator 122–134 不看候选，418–443 发布后同代仍须提交。若当时槽已为 B 或后续存在新 A 提交，不能用该路径解释；Q 87/91/105 排除此对照下的情况。AppController 686–747 批次取消后丢弃两份结果，785 起单链只重建一份；顺序对照可推翻“所有双链均失败”。BRIRLibrary 315–329 回落新名，停态匹配仍用旧偏好，AppController 2291–2303 精确匹配展示；直接旧名存在时不回落。未修改任何上述判据。

## 预览与 PCM

P 1–63、64–126 两次除轮号外一致。96k/64，P 分区 512。独立预期：冷启 D=512−gcd(512,64)=448，前七回调可消费初始延迟；热挂若沿用无房 D=0，七个不完整前缀都要产出，第八回调才完整提交。配置时图和引擎 D 分别 448/448、0/0，槽身份正确，计数均 0/0（2、29、65、92）。有效阶段逐回调 D 未变。冷启 3–26、66–89，热挂 30–53、93–116。各 6 个完整八回调周期（每轮前两周期信号、末周期补零），冷每周期预览/提交 **0/1**，热 **7/1**，总计 0/6 与 42/6。复现预览次数差，不说明时间或功耗。

96/96 回调双耳边界 NaN 哨兵未被改写；每耳每路径每轮 1536/1536 有限，冷启动延迟前缀为零（27–28、54–55 及 +63）。各自去 D 后比较全部 1024 帧有效输入，尾补零仅供冲刷。P 56–63、119–126，首差零基，误差为绝对值峰；每格每轮 1024/1024 有限。

|比较|左 首差 / 峰|右 首差 / 峰|
|---|---|---|
|冷−单位参考|0 / 5.9604645e-08|0 / 6.7055225e-08|
|热−单位参考|1 / 5.9604645e-08|0 / 5.5180863e-08|
|热−冷|0 / 6.7055225e-08|0 / 6.7055225e-08|

**复现严格数值不等**，冷热共比较 4096 个耳样本。未事后设置通过容差。两者对单位参考也有同量级差，不能据此断定可听、错位或具体误差成因。直接调度和槽内卷积，未验证完整 IOProc、混音、淡入或长 IR。

## 最小重建与差异

按 [执行合同](../../VAL_EXECUTION.md) 分别把 G 置为 requests、preview；[STATUS](STATUS.md) 列出八原件及六源 SHA-256、逐文件行段与拼接次序。固定对象 `Sources/AudioStage` 下按该清单拼接；保留 RenderLifetime、PartitionSchedule、MIMO 全文和 BRIR 值类型。仅在切片放开访问；渲染壳固定 currentSampleRate=96000，去掉无关 surround.collect，保留双槽、gate、schedule、align、begin/commit、drained setter。原 MIMO 自带 unchecked，未新增。无真实默认构造器、扫描、设备或业务文件。关键重建代码如下，片段分别置于对应切片，不是独立模型。

```swift
// 共同单位 IR，p 为 4ch stereo4ch，22 个数组，其余空
var ir = [[Float]](repeating:[],count:22)
ir[0] = [1]; ir[1] = [0]; ir[2] = [0]; ir[3] = [1]
let prepared = PreparedBRIR(preset:p,sampleRate:96000,roomTail:t,autoLevelApplied:a,
 appliedAutoGainDB:0,directPeakDelaySamples:0,format:p.format,speakerIRs:ir,
 activeSpeakers:[true,true]+Array(repeating:false,count:9),maxIRLength:1)
// preview：引擎 counts=[0,0]，原 processExactBlock 入口仅加
counts[commit ? 1 : 0] += 1
// 新 r，gate.close()；e 为上述 prepared 构造的原引擎
if !hot { r.setMusicBRIREngine(e) }
r.configureSchedule(fixedFrames:64)
if hot { r.setMusicBRIREngine(e); r.alignDrainedEngines() }
func sample(_ i:Int,_ c:Int) -> Float {
 guard i < 1024 else { return 0 }
 return Float((i*(c == 0 ? 73 : 151)+c*97+1)%2039-1019)/8192
}
// gate.open；逐块 enter(session)，l/h 为 sample(64*block+j,0/1)，x/y 各 65 个 NaN
r.music.current!.renderStereo(inLeft:l,inRight:h,frames:64,modeRaw:1,
 wideEnvelopment:false,destLeft:&x,destRight:&y)
r.gate.leave() // 收集前 64，检查下标 64；末尾 close
let delta = zip(leftAligned,rightAligned).map { abs($0-$1) } // 两条同耳序列
```

requests：保留原偏好 getter/setter，defaults 改 `[String:Any]` 的 string/object/bool/set/remove；可用项为 A/B/C/D/nil/throw 加 `.wav` 或表中子集。URL 仅固定 state 下组成标识，exists 比较 items.url.path，inspect 按 URL 和相对名返合成项。加载器返回上式、throw.wav 抛合成错误；工厂仅 nil.wav 返 nil。设备固定 96k，注册/活动布尔假件，主淡出零已达，无关空间配置、持久化为空，refresh 只跑原两项模型映射及 cleanHeader。两个 detached 闭包首尾以 Mutex 累计进入、峰值及 defer 退出；加载器另计。槽仅加候选、退役读取及打印，FIFO 只读 fifoInCount。最小握手：

```swift
// 停态 gate 已关，初设偏好后调原 prepare，随后开 gate 并置注册及活动
let old = d.musicBRIRSwapTask // 实测在 selectMusicBRIR(B) 之后保存
// 原等待换虚拟 tick，次数及 guard 不变；首个 5 步且 pending 非空时
let reader = r.gate.enter(r.gate.session)
if kind == "during" { d.selectMusicBRIR(filename:"A.wav") }
if kind != "timeout" { r.musicBRIRSwapDoneFlag.store(true,ordering:.releasing) }
// 首个退役 4 步确认 pinned 再 leave；换代例另走 revision+=1、关门停用、
// advanceSession、cancelPendingCrossfadesWhileStopped，不注入完成，等待后停态重建
await old?.value
// 双链目标：启动后仅武装下一次加载；h 为一次性双信号量
 d.toggleBRIRAutoLevel(); let batch = d.brirBatchSwapTask!
 if await h.waitForArrival() { d.selectMusicBRIRRoomTail(.tight) }
 h.release.signal(); await batch.value
```

加载阻塞在假 loader 内 arrived.signal 后有限等 release 4 秒，控制侧全局队列经 continuation 等到达 2 秒；超时标无效并放行收尾。发布前反选在 B 到达后做；完成后反选先 await；反向替换为 Atmos 尾长；异键每次保存任务并等对应到达，统一释放后逐一 await。再等两单链、批次、串行尾任务。虚拟回执只证明指定交错下的控制语义，不证明自然时序或真实 DSP 完成。无测试发现、应用、AU、文件观察或真实音频调用。

## 执行与释放

原会话核 C、工作树、路径、工具、空状态和授权 B 槽，按合同先 Q 后 P，独立 HOME/tmp/cache/out，`xcrun --sdk macosx --show-sdk-path`，`env -i` 下 swiftc Swift 6、-O、-j 1、arm64-apple-macosx26.0 三源各一次。分别 `nm -u`、`otool -L` 后才用合同 `env -i` 固定 G 和绝对 state 执行一次。Foundation URL 仅构造/比较，Accelerate 为 vDSP，Dispatch、Swift 并发及 async main 退出为本进程运行时，弱链接 Metal/IOKit/XPC 为覆盖库，无相应业务调用或未解释设备、配置、进程控制入口。无编译失败、重跑或换源。

```text
SHA-256
Q probe  fd91c99af59032f4ceaad1f132510aee333492b7a75c35c1ad21ac75e841bbe4
Q events d2549bea7492df302dca9cc8b1bf6f3c3e64e738583666d4110f06ea2cdff4a6
P probe  8fcc24930a64fb1c3f44106a4a4322f3c4e711f95541be53cacbdc93a1384376
P events 4c73d42375b6d03ae3d132e0ca764ffee7c432e82b4560aa0cce475389cf746e
```

Q 36/36 末态 loader 和 detached 均 active=0、failed=false；12/12 加载到达与释放、16/16 退役读者释放，未见 invalid-stop。两组前台已退出，无本人等待者、任务或窗口持有，B 已释放。state 均空，限定源码差异及状态空。R 按约保留至负责人验收后另行确认。仅交本人状态和报告，无产品修改或验收结论。

FROZEN AS-039-VAL-004 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
