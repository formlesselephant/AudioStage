# AS-039-VAL-005 r1 · AU 档案到 Wet

**E3，复现条件性反例，不是产品通过。** 缺失请求在保存后丢失；反选 P 最终仍挂 Q；第二次挂接失败后有实例无块、重选无效。热切换有前段非零输出。迟到实例覆盖 None 仅证明分段调度下的结果，未证明完整同步重连可这样交错。请 AS-LEAD-01 独审。未读其他成果或既有测试，先验见 [STATUS](STATUS.md)。

## 取证口径

开发树 development/v3.9.0，固定 C=`0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，commit、三对象、3.8.0 / 1 模板符合[共同规则](../../VALIDATION_RULES.md)，前后 C→HEAD 与限定路径工作区、索引无差异。R=`/private/tmp/AS-039-VAL-005-r1-44316a7`；下称 S、T 分别为 `session/out/events.txt`、`selection/out/events.txt`，行号从 1 起。两组 0700 独立根，独立 src/state/home/tmp/cache/out，固定参数全数组相等才进入。每序列新内存 defaults、合成 plist 目录、实例和图；重建保留原存储及内存 JSON，换 Host、管理器、协调器、引擎，不是进程重启。

`STATE` 顺序：场景、管理器 UID、管理器 Hz、selected、实例号、required、块 owner 号、pluginLoadError、全局 last、当前档案 ID、smooth 次数、排空等待 tick。0 无实例，- 无值。渲染固定 96000 Hz；无实例时管理器可能仍报默认 48000 或此前 96000。`PCM` 顺序：参考稳态、首非零帧、峰值、最大绝差、首超差交错索引、超差样本数、末 L/R、逐块 owner 调用增量、逐块首 L。每次 12×512×2=12288 样本，输入双声道 .25、房间关、单位增益，逐样本有限与未写哨兵、首尾越界哨兵；首非零不等同新 AU 首样本。无块时以 owner 缺失和实际 PCM 交叉判断。T 的 .25 是 None 或单位增益参照，不替缺失插件定义降级策略。

## 实测

- **S：给定条件未复现错键、错误稳态。** 6 个初态、22 段。两种防抖时序各两次：S1–72、73–143、168–239、240–310。A/P→B/P→A/P 每轮同一 P 实例恢复，Q 热换及重建各新实例；每块该 owner 调用一次。A、B、回 A、重建 Q 共 16/16 段首非零 191，稳态 .125/.0625/.125/.25，最大绝差 ≤3.20e−8。S22–27、189–194 放回后保存再切，S94–102、261–269 切后放回已取消；前者保存内部 cancel 自身，不能仅凭任务结束时 cancelled 判断未写。独立按单字节 UID 计算 FNV 低 32 位，复读 `Devices/A_860222ec/{P,Q}.plist`、`Devices/B_86022805/P.plist`，18 文件符合初态；WRITE 未见错键。错误对照 S144–167、311–334 将 A/P 改 .75，2/2 检出 .1875，首差索引 382。
- **S：热换全段反例 4/4。** S50–51、121–122、217–218、288–289，Q 实例 2/5/9/12 每块各一次，末双耳 .25；首非零 0，首超差索引 48，即帧 24 左，每段 334 样本超差，最大 .00060194。与前 191 帧尚含上段延迟输出相符：引擎 778–790 换块，协调器 287–311 重新淡入，未像换采样率那样重新配置限幅器。**不是旧 P 块仍被调用的证据**。虚拟等待期间无 IO 回调，未测持续回调正常淡出，也未逐帧留存以区分全部延迟来源。
- **T：缺失请求，两个入口各 2/2。** T1–27、506–532，nil→B/missing，selected=nil、required=false、无块、.25；T100–146、605–651，P→B/missing，P 仍 required，实例 3/23 使用 B/P，.0625。均无加载错误。切换时档案仍是 missing；显式调用原 persist 后重建分别为 nil、P，不是切换当场写入。AppController 602–625 未命中目录与已选同项共用回落，552–567 保存当前选择。对照 T28–99、147–238 及对应 +505 行：Q 两入口均 required、实调 Q、.25；None 均无块 .25，但 nil 入口保存后显式 None 也丢为 nil，P 入口保留 None。仅核错误字段和假 UI，不断言真实界面提示。
- **T：迟到 P，分段复现，整条宿主时序无法验证。** T249–280、754–785 工厂已到、B/None 应用后且最终 sync 前放回，P 9/29 挂上，required=false 仍实际 .0625，B 持久为 P，重建 required=true。T294–311、799–816 先 sync 后返回，工厂见取消，2/2 无块、.25、None 保留。AppController 603–611 在无 descriptor/实例时不进取消分支，1875 另有取消。1949–2088 的同步重连内部无 await，不能从夹具拆段推定在该函数内可插队；1074–1082 另有先应用后排队路径，未执行完整路由调度。两器同率，不能证明跨率结果。
- **T：P→Q→P 反选 2/2 复现。** T332–365、837–870，第三次 smooth 入口为 nil、尚未摘块时反选 P，1158–1160 同项已有实例早退；随后原任务完成 Q，A/96000、required=true、Q 13/33、.25 而非 .125，last 与档案 Q，重建仍 Q，无加载错误。只模拟该边界的重入，不证明 UI 事件频率。
- **T：挂接失败。** T369–413、874–918 正常 P .125，重选无需新挂接。T414–461、919–966 第一次 nil 操作失败，25 tick 后释放，required=true、无选择无块、全零；重选步骤到 3，恢复 .125。T462–505、967–1010 第二次非 nil 操作 2/2 失败：ENTER 2 指向 19/39、COMMIT false、LEFT 2 25；A/96000 已选 P、实例存在、required=true、owner=0，last=P、档案 nil、无错误。重选仍 2 步，前后各 12 块均零，重建才由 last 恢复 .125。对应管理器 176–202 先记选择，宿主 1914–1917 失败直接返回，1158 只看实例。不能将选中等同挂接成功。

## 重建与差异

按[执行合同](../../VAL_EXECUTION.md)逐文件 `git show` 到 original、同对象二次 cmp；未导出测试。以下为 UnderTest 拼接顺序，行号指 C，未列部分不入探针：

1. RenderLifetime、PartitionSchedule、LookaheadPeakLimiter、AUOutputSafety 全文，TapInputLayout 1–50；RealtimeRenderEngine 1–823、846–1684、1863–1894、2028–2067、2090–末。移除 IOProc 注册与设备解析；未用多声道 fatalError、BRIR/环绕指针必须零，未用引擎仅陷阱类型。保留原 processIO、立体声、pull、输出安全、限幅和淡入；加 required/owner 只读。RenderEvents 改内存事件记录，不注册监听。
2. AUStateStore 1–11、25–末，强制传入目录和 Memory，记录 WRITE；PreferencesStore 1–34、72–162、173、175、197、207–218、550–561、573–620，Memory 字典、活动参数内存字段、房尾仅 control/full，保留档案 JSON、键与选择。AUPluginManager 5–10、23–25、45–79、122–291、322–末；catalog=P/Q，描述整数，假单元、总线格式、观察树、分配标志，无扫描/通知。直接进入原 scheduleDebouncedSave，未测参数通知队列；500 ms 用单次到期回调后 checkCancellation，非墙钟。
3. AudioPipelineCoordinator 36–38、58–65、78–79、103、118–120、270–354。假硬件 registered、pause/start，off 模式；等待循环保留上限，5 ms 改累计、1 ms 改 tick；目标操作前真实 gate.enter、defer leave，非真实争用。AppController 294、552–627、1155–1174、1859–1885、1901–1931、2022–2035，Host 壳提供假设备、运行态、UI、依赖；摘块前/工厂内/防抖到期用一次同步回调，返回即释放，无无限等待。开放 private func、计量类型与防抖任务访问。未整体运行 AppController、HAL、VC、真实 AU、真实 defaults 或 DSP 房间。

最小驱动逻辑如下，实际三源留 R，非直接装块。每序列 i=1,2，各自 store.saveState 三键，preferences.saveDeviceProfile 写初始意图；以原管理器 load 的 fake fullState.gain 绑定实例原子计数器。

```swift
// route(uid)，仅对已启用 A/B
h.applyDeviceProfileIfNeeded(for: uid)
e.gate.close(); precondition(e.gate.drained); e.isActive=false; p.hardware.registered=false
h.stopped(h.device) // AppController 2022–2035
 e.setSampleRate(96000); e.prepareForFadeIn(); p.hardware.registered=true
 e.isActive=true; e.gate.open(); p.state = .running
h.syncPluginLifecycleForCurrentState(); await h.activeLoadTask?.value
// fake block: pull(flags,time,512,0,abl); for c in 0..<2, i in 0..<512: plane[c][i] *= gain
// 热换 h.selectPlugin(at:1)，反选在 nil smooth 前 h.selectPlugin(at:0)
// fail=1 或 2: if step==fail { precondition(e.gate.enter(e.gate.session)) }; defer 对应 leave
// 每块 processIO 单交错 ABL，索引 2*t+c；延迟 96000*0.002-1，淡入 4320 帧
progress=min(1,progress+Float(1.0/4320.0))
let ref = t<191 ? 0 : expected*0.5*(1-cos(Double.pi*Double(progress)))
```

仅 T 同项重选未新挂接时按连续流从稳态比较。判据绝差 ≥1e−5 计错，未用已有测试断言。两组均按合同 `env -i`、Swift 6 `-O -j 1`、arm64 macOS 26.0，先编译再逐项 nm -u、otool -L，后单次执行。S 首编 L1984/2166 私有 StereoMeteringSample 可见性错误，仅放开该类型后成功；两组 L2236 未修改的 surroundBusRMS 警告源于移除环绕。仅 ABL 内存访问与分配、Swift 系统 overlay、运行时、数学、Foundation JSON/plist 和固定 state URL 文件 IO，未见设备、真实 AU、defaults 或外部进程入口。S335、T1011 DONE；28/80 对 smooth 进出，14/40 对工厂进出，4 次注入读者全部 LEFT。前台已结束，B 释放，R 保留待确认。没有重跑、修改生产、提交或接力。

### SHA-256

```text
UnderTest 两组 9cd9d63a950b521b87f11073b408e519854733b3c5120e79b5beaa52dac66f20
Fakes 两组 4326dae3b807564dd61e58023128878fc1e01ee54db4874bb7ea4a9884c37c5c
S Probe 3af5147df9097120d7760858ab5f5c7a826ace0e9a96223063fbfa7db2c6a402
S probe 57680027ea6941457aea3793601db51e3b8d5c46b66c99030a6366c8978f030a
S events 127bb109d110c79f6e0e111716066dc6badf19b0b250655b3f99399cb5a1eb7d
T Probe 0fd60fde95a1bb119dbd51c3eaefeaf7e4b63546e3afb713ef8d49183bc84888
T probe 690ef165d65be9557ca4778d554723bc7214afa711e9bcf62172e5ffa7fdb925
T events 930c84e5012fec98ea391aeec59562d23ab08fb96ff93f9b3bc86c665c0ce5f0
original:
RealtimeRenderEngine 35ccea0ad201c44d66227eca05f7ef0e57badecc8766fce67e6ad017aea85be1
RenderLifetime 02a9d7ef62bf214863b1da24d76c835d5ec774515ea5ee3176f5c73440f97a9a
RenderEvents 8fe6891d04bce117c5fd773c15612931cd2616af0e5717c8bd33e37bbfb09ab7
TapInputLayout a9d9ea238712f98310acfdd6124a49d3b1cba3d49c7e380fa642679fca35de3d
AUOutputSafety d72e120ffc623f7881cd11052289cdad405a7839634409d739da99007c8260ee
PartitionSchedule 5188101638ad3b48c90edd9ac419977664fdc5f815d9125a1d1df3a429cab8c0
LookaheadPeakLimiter befe2ca28648c98ed72db26d155705a7b7761c0e92427dc968219b8c9a631b0f
AudioPipelineCoordinator b35887bfa6d7ce2db329c1f090764670974a5d0ce1e7e9ebb2d4eeaeb946dedc
PipelineHardware 90fa0e0ddc4084aae34e029fbba56e262f0c3c569542925d300adb4bf63093f0
AUStateStore 7bf91cd4010fd9d0a37ebcb530060d30c125efde108a994ae63bed1814488be2
AUPluginManager 6faea803a3271738b47cae5da1d493a8d94d1dbb3c1757638ca1b68736438a61
PreferencesStore 94eec05adf634aa5605b784c5f0edef7e8fd1b4982892cf9f4f4df30e2dfdf90
AppController be8e8b8833130f00b6493930746a7058a967827f3913a876545dacd00cd7f597
```

FROZEN AS-039-VAL-005 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
