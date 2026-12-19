> 脱敏归档副本 · 非原件，不代签。原件与本副本摘要见 [REVIEW](REVIEW.md)。

# AS-039-VAL-001 r1 · 无声合成验证

## 结论给 AS-LEAD-01

本轮 E3 只证明固定方法在以下输入和接缝下的行为。**复现五类反例，不是产品通过。** 各目标排序从新初态重复两次，各 2/2。已在会话分批告警。未以真机追证。

| 反例 | 直接证据 | 能推翻更宽说法的对照 |
|---|---|---|
| B1 未授权待机丢失捕获保护 | 未决定、拒绝、关闭均在 30 秒执行 destroyTap，票仍 pending，通知前无假 Tap | 29 秒唤醒取消则保留；不等于真机已泄音 |
| B2 换代覆盖用户降幅或静音 | 后投递时 V .05 被写回 .60 或 mute 1 被写回 0，票清零；旧代未生效 | 先投递两端保留 .05 或 1；不是物理音量被写高 |
| A3/B3 无标量、未播种、允许本连接 | 有监听且收到两次 mute 1；P 写 0 次、两次实读均 0 | 预先 seed 即使返回 false，mute 缓存也能建立，首次写成功 |
| B4 同名非可信设备进入写路径 | X 单独出现时收到速率、布局、标量、静音、默认五类请求 | 存在首选 UID 时双序均选 V，X 写 0 |
| A4 迟到的默认切换丢恢复凭据 | 两次旧值后才生效，退出和重建均报 true，journal 已无、实际为 V | 同步回到 P；第三设备未被抢回；preparing 不强行改选 |

C5 给定条件未复现块内漏样：8/8 到屏障，44 个应静音块共 45,056 个样本精确有限零。不能把回调写零外推为 Tap 仍存在。

## 身份、隔离和证据口径

用户重新单项委托、重新确认串行 LOAD-2；本会话未参与实现或对应审查，非盲，已知任务假设及首次领取前的模板差异。未读其他任务成果。准入文档 HEAD `44316a73daf900da613abe05356546c6359608c0`，路线图末格所在行首 `AS-039 VAL Open`；开发树 `<开发工作树>`，分支 `development/v3.9.0`。唯一 C=`0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，commit；Sources / Tests / plist 分别为 `2e0a42f0eb281ba95921d8713c0eedb630608661` / `6a609eb522cbcc5b08670c0fade3307b1652c888` / `d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`。模板 3.8.0/1；交付件 3.9.0/390.0.9 仅按负责人标识，未访问。限定路径 C 对 HEAD、工作区及索引无差异。

`umask 077`；排他创建交接与 R=`/private/tmp/AS-039-VAL-001-r1-897f1be`，真实路径、本人所有、0700；组各有 src/state/home/tmp/cache/out。STATUS 先记 Running 和独立预期。仅取 BRIEF 白名单 17 个 Swift，逐个 `git show "$C:Sources/AudioStage/$f.swift" > "$R/original/${f##*/}.swift"`，同对象二次输出 `cmp -` 及 `shasum -a 256`。用 `python3 -I -B` 标准库按下列闭区间拼接、生成夹具及比对，复核所有列出片段按顺序匹配。无测试发现器。实验后才 `git grep` 点名测试断言，如 RouteVolumeIntegrationTests:76,80,95,99–100、RouteRecoveryTests:33–39、RenderLifetimeTests:237；仅作索引，不推定覆盖或通过。

每组 G 依次 controls、routing、render，D=$R/$G，核物理路径与空状态。实际命令模板：

```sh
umask 077
SDK=$(xcrun --sdk macosx --show-sdk-path)
cd "$D" || exit 1
/usr/bin/env -i PATH=/usr/bin:/bin HOME="$D/home" TMPDIR="$D/tmp" CLANG_MODULE_CACHE_PATH="$D/cache" /usr/bin/swiftc -parse-as-library -swift-version 6 -O -sdk "$SDK" -target arm64-apple-macosx26.0 -module-cache-path "$D/cache" src/UnderTest.swift src/Fakes.swift src/Probe.swift -o out/probe
/usr/bin/nm -u out/probe
/usr/bin/otool -L out/probe
# 仅编译成功并复核后，独占新输出
/usr/bin/env -i PATH=/usr/bin:/bin HOME="$D/home" TMPDIR="$D/tmp" "$D/out/probe" "$G" "$D/state" > "$D/out/events.txt"
shasum -a 256 src/UnderTest.swift src/Fakes.swift src/Probe.swift out/probe out/events.txt
```

SDK `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`。nm 用 rg 分类、otool 部分用 awk 取库名。核构造、析构、默认值、失败路径及链接：仅 A 的显式本组 JSON 有业务文件 IO；B 无持久化；C 的 CoreAudio 符号为 ABL 内存分配和集合访问，非设备接口；无实际 HAL、AU 创建、配置、网络、外部进程入口。各 @main 严格比较 `Array(CommandLine.arguments.dropFirst()) == [G,固定绝对state]`，否则返回。未运行旧二进制。A/C 各编译一次；B 首编译缺 VolumeWarningPanel，补 Panel 类型别名；成功后运行前又校正首次 mute 初值和 29 秒时钟输入并重新编译、复核。三组各仅运行一次，组内双份。无动态异常退出、超时或跳过的计划内夹具分支。下面序号为各组 events.txt 从 1 起的行号，第二份按偏移相加；忽略轮号与字典显示顺序，两份逐行相同。分母是构造次数，不是现场概率。

## A controls · 20 种 × 2，414 行，偏移 +207

切片 OutputControls:1–19,55–末（去 `= HALOutputControlIO()`）；RouteRecoveryStore:2–8,21–末（去 URL.applicationSupportDirectory 和 SystemDefaultOutput 默认值）。协议保持不变，错误类型只保留 invalidPropertyData。无真实默认对象。IO 以 1=P，2=V，3=P 新 ID，4=X；每端字典键 volume=element、mute=9+element，存在即有属性且可写，读缺失为 nil，写失败不变，否则存请求值或给定量化值，记请求、结果、实存值。独立 `value` 回读，-1 代表缺失。各行两份结果一致。

| 序号 | 输入及先后 | 实测 |
|---|---|---|
| 1–7 / 8–21 | P 仅 mute 0，V volume/mute 均 0；不 seed / 先 seed，再 V mute 1 连报两次，protecting=false | 累计写 0,0 / 1,1；P 实读 0,0 / 1,1。后者 seed 返回 false 指标量，不能等同未播种 |
| 22–27 / 28–42 | seed 前 P 缺 mute / 存在但拒写 | 0 次、读 nil / 累计 1,2 次失败、读 0,0 |
| 43–60 / 61–82 / 83–97 | 先播，保护中 .60→.90 / .05 / mute 1→0，均两报 | P 写 0 / 1 / 0，读 .60 / .05 / 1 |
| 98–101 / 102–117 | .625；.70，写固定回 .68，previous 复用后再外改 .69 | 不写；请求 .66，回 .68 成功，同步长不重写，.69 再请求 .66，累计 1,1,2 |
| 118–129 | .70 请求 .66，返回成功但读 .70 / .69 | protect 均 nil，无效下降或超界未放行 |
| 130–144 | L/R=.80/.90，R 写失败；再 apply(.volume,.40,reductionsOnly:true) | 两次均先 L 成功再 R 失败，protect nil，apply false，终 .40/.90；不保证字典枚举顺序 |
| 145–156 | 仅 L / ID1 改 X / ID1 消失、3 同 UID | 旧端均 nil 且 0 写；新端独立 .70→.66 成功 |
| 157–169 | P→V 同步，退出 restore，再新 store restore | engaged V→true 无记录 P→true P |
| 170–179 | change 接受后 current 连返两次 P，第二次取值后即生效 V | activate 抛 Virtual output not confirmed，requested P；退出 true 无记录 V，重建 true V，未请求 V→P |
| 180–189 / 199–207 | engaged 后选 T，直接 restore / 先 relinquish | 都 true，删除记录、保持 T，无反写 |
| 190–198 | change 抛错，preparing P，模拟外选 V | 两次 false，保留 preparing V，无反写 |

最小重建：每种新 IO、VolumeMirror、URL=`state/<轮号><模式>.json`。`if seed { _=m.seed(from:p,to:v) }; io.x[2]?[9]=1; for _ in 1...2 { m.changed(.mute,from:v,to:p,protecting:false); print(p.value(.mute)) }`。OutputControls:178 首事件仅记 last；重复命中缓存。迟到默认用 `change(P,V){left=2}`，`current(){let r=now; if left>0 {left-=1;if left==0 {now="V"}};return r}`；同步写直接更新，校验 from；捕获 activate 错误后 `s.restore(); RouteRecoveryStore(url:u,output:d).restore()`，每步独立查文件是否存在、解 JSON phase 和 d.now。RouteRecoveryStore:78–末在当前非 V 时移除记录；VirtualReceiverManager:280–285 的 catch 会调用 restore（E2，A 不运行该外层）。重建非 OS 进程重启，preparing 用抛错而非杀进程。

## B routing · 19 种 × 2，900 行，偏移 +450

以下为 E3 方法拼接，不是完整 AppController。按列出顺序重新包入 MainActor 类，除列明替换外保留原判定：

- OutputControls 同 A；AtmosClock 全部（纯函数和注入式 negotiate）；RenderLifetime:1–47 gate。PreferencesStore:166–171,216–218,250–296（会话、启用及 known），ceiling=.66，内存 enabled={P}、known 空、autoStandby=true。RealtimeRenderEngine:80,151,169–175,185–188,476–479 原 active、invalidSession、票、arm/authorize；首信号输入用 `volumeTicket.compareExchange(expected:t,desired:t|1,ordering:.acquiringAndReleasing)` 后调用 confirm，不是 PCM 触发。
- AudioPipelineCoordinator:35–36,38–39,97,101,118,138–178,239–284；保留串行任务、revision、取消、停机顺序。硬件 registered/tap 布尔，pause 可抛错，unregister 清 registered，destroyTap 记事件并清 tap；已淡出、无 DSP 所有者，释放/复位接口空操作。5ms 等待替换为 tick，未进入。非真机 Tap 管理器。
- VirtualReceiverManager:1–22,96–135,140–182,242–328,333–336；328 内以 registry.attach(id,generation) 代 329–331，移除清 monitored ID。保存代次后手动按序送入原 318–326，不替换 generation guard。CoreAudioHelpers 同名内存接口，UID/ID、设备顺序、当前默认、时钟表、布局记录；recovery 仅同步切换/恢复到 1 并记结果，不将此替身当 journal 证据。所有 OutputControls 构造显式传同组 io。
- AppController:10,493–550,1027–1059,1463–1510；private func 放开给驱动，20ms 改 tick 记时、yield、checkCancellation；30s 改 `try await self?.clock.wait(Self.standbyTimeoutSeconds)`，AsyncStream ready 后投 29、30，到阈值复查取消，取消流抛 CancellationError。主队列改排入手动 FIFO，面板替身 present/close/answer，close 回 false。activity 为内存快照，refresh 为空、reconnect 只记 isStandbyActive、release 转入 manager 恢复。未执行 UI、真实进程目录、完整重连、HAL 回调注册和析构。

最小重建：各例清空队列和设备表，P=1/96k/mute0，current=1，新 Host，currentOutputDevice=P。`prepareVolumeSession(P)` 票 2→6；可选下述虚拟准备；模拟启动 tap=registered=isActive=true、state=.running，可选 activate。`signal(6); confirmFirstSignal(6)` 后在同一主执行器未让出时执行用户变更和可选早通知；`await volumeCheckTask?.value` 后排空 UI 队列，再执行晚通知或面板选择。票 6=等待、7=确认中、0=已授权。固定 DAC 用无标量，首次及三轮 levels 都失败，两次 20ms tick 后显示面板；**不是**存在该属性而 IO.read 连续抛错，未测该另一故障注入。E2 OutputControls:79–89 两者都返回 nil。

| 序号 | 排序 | 实测 |
|---|---|---|
| 1–15 / 16–30 / 31–46 | 未决定 / answer(false) / close；无活动 schedule，等 ready→29→30→await timer，置 active 尚不通知 | 三例 blocked=6，29 秒 Tap 在、票 7；pause→destroy(true)→reconnect(true)，截止和通知前 Tap 不在，registered=false，票 7；合计 6/6 |
| 47–61 / 62–64 / 65–77 | answer(true) / 冷启不建图 / 清 enabled 后 invalidate+stop | 授权票 0 正常待机销毁 / 无 Tap 无 timer / 主动 stop true、Tap 无。停用未走菜单全链 |
| 78–89 / 90–102 | 29 秒置 active 并再次 schedule / pause 抛错 | 取消保留 running Tap；失败为 error，Tap 和注册仍在、active 已清，未报 standby。未证该失败叠加虚拟恢复 |
| 103–128 | 无标量，canSeed=false，V mute 初 0，listen 代 2；允许后置 1，按代 2 连投两次 | 票 7→0、blocked 清，protecting 仍 true；两次均读 V=1，累计 P 写 0、独立读 0。不是没装监听 |
| 129–172 / 173–211 | P=.60，播种 V 后首信号，V=.05，代 2 早 / 晚投 | 早：P 请求 .05 成功，两端 .05；晚：重播写 V .60 成功，代 3、票 0 后投旧代，两端 .60 |
| 212–253 / 254–292 | 同上改 V mute=1 | 早：P 写 1 成功，双端 1；晚：V 被写 0 成功，代 3、票 0 后旧代无效，双端 0 |
| 293–328 / 329–366 | 已授权后 ID1 换 UID，V 降 .05 投当代；另例再接 ID3=P、prepare、confirm 旧票 | 无错写，旧 P 字典仍 .60；仅复用时原票仍 0，不证重新保护。新 ID 票 10，代 4，迟到 6 未放行 |
| 367–387 / 388–408 / 409–429 / 430–450 | 同名候选 X / XV / VX / V | 选 4 / 2 / 2 / 2；每个被选者各收速率 48→96k、布局成功、volume .10→.60、mute 1→0、默认切换成功各一次，再恢复 1；未选者零写 |

虚拟重建：V=2/首选 UID，X=4/UID X，同名 BlackHole 16ch、16×16，初 48k 支持 96k。`findVirtualReceiverDevice → AtmosClock(P,v,session:6).negotiate(entry:true,current:{true},read:表,write:更新并回读) → prepareVirtualDeviceBeforeAggregate(canSeed:preferences.hasVerifiedLevels,...,sampleRate:96000) → 假启动 → activateDefaultOutput`。保存 g，手动 `handleVirtualChange(c,deviceID:2,generation:g)`；各例结束 restoreRealOutputIfEngaged。E2 对应 AppController:121,1430–1448,1810–1816,1837–1840,1971–1982,2044–2086；Coordinator:193–205 待机分支不建 Tap。证据止于调度 stop 和 reconnect 调用点 1498，未实跑后续重连；早晚投递不代表实际队列概率。AppController:2051–2057,2078–2083 的接管异常可写 pluginLoadError，字段名不足以归因插件；未验证真实插件、AirPlay、身份真实性或自然选路。

## C render · 4 种 × 2，324 行，偏移 +162

RenderLifetime 全、TapInputLayout:1–50 加右括号、PartitionSchedule 和 LookaheadPeakLimiter 全、AUOutputSafety:1–8,17–末（无 AUAudioUnit 扩展）。RealtimeRenderEngine:1–415,449–464,476–479,553–555,622–630,704–790,847–1684,1863–2113,2178–末；1684 和 2113 签名后分别填 fatalError，不可达的多声道渲染和离散旁路；空间类只提供陷阱成员，SpatialMode.off raw=0、AtmosGainPreset.zero=1。无 registerIOProc、设备布局查询或 AU 实例。增只读 word 与 flush。RenderEvents:8–9,25,48–53；以原子 OR 待发位、MainActor 手动 exchange(0) 后按原顺序投递替代线程，不验证真实中继时延。原 processIO、gate、判票、布局检查、pull、限幅、末检及写出未改。

最小重建：新引擎 close gate，configureInput([2],physical:[],channels:2,planar:false)，setSampleRate(96000)，configureSchedule(fixedFrames:512)，注册假块和原 onFirstSignal/onInvalidLayout 记录器，active=true，open。每块输入交错 512×(.125,−.25)，输出 1026 个 Float 预置 99，首尾留界，mData 指向第 2 个，4096 字节；坏输入仅改 mNumberChannels=1。全局非主队列调用 `processIO(...,session:e.gate.session)`，每次检查 status、边界、双耳各 512 的非有限数、非零数、maxAbs、首非零、末值。假块及握手核心：

```swift
// 假块内，原 pull 直接写提供的输出 ABL
let status = pull(flags,time,count,bus,data)
if calls.wrappingAdd(1,ordering:.relaxed).newValue == 17 {
    hit.signal()
    if ack.wait(timeout:.now()+5) != .success { failed.store(true,ordering:.releasing) }
}
return status
// MainActor 在派出 1...17 后
let reached = hit.wait(timeout:.now()+5) == .success
if reached && mode != "control" { e.armVolumeCheck(4) }
ack.signal() // 未到也释放；等 done 最多 6 秒，后续逐块 5 秒，失败废弃
```

第 17 块位于 946 入检后、1467 末检前（1133 调用假块）。18 后尝试旧票 2；仅 layout 插入 19，只有 late 在首次 flush 前换票 6；20 后再次 flush，尝试票 4，late 再试 6。21–32 观察恢复。未插入 19 的序列实际 31 块，非丢块。

| 序号 | 排序及屏障回执 | PCM 和票据结果 |
|---|---|---|
| 1–39 | control，0→0 | 16、17、18、20、32 双耳非零各 512，max .125/.25，首 0；无 pending 授权失败 |
| 40–79 | arm，0→4 | 17 票 4，18/20 票 5，均全零；notice 4，授权 true，21 双耳首 0、峰 .004282534/.008565068，32 恢复 .125/.25 |
| 80–120 | layout，0→4，19 错布局 | 17–32 全零，bits 12 仅 invalid，无迟到确认，票 4 授权 false；恢复合法输入也不解锁 |
| 121–162 | late，0→4，18 后 5→6 | 旧 bits 8 未触发旧通知；20 票 7，notice 6，4 false、6 true；17/18/20 全零，21、32 同 arm |

250 块全量统计：非零状态码、边界破坏、非有限均 0；应静音 2×(3+16+3)=44 块，双耳非零数和峰均 0、首非零 −1；票 2 成功 0/8，late 旧 4 成功 0/2，正确放行 4/4。8/8 drained，假块调用数每份依次 31/29/17/29；无超时、空间替身或 AU 故障。未证末检至写出原子性、AU 退役、其他帧长/采样率、并发自然发生率或硬件输出。

## 指纹、退出

SHA-256 每组依次 UnderTest.swift / Fakes.swift / Probe.swift / out/probe / out/events.txt：

```text
controls
5d626d818aa805efbde1b3a92ac1a0775be7c9f1571c780c9fa4904c0c569d73
1fd48647f9165611f3f82fe3e5dec9cf0f85db4f5f5545b719a825509d8f1343
e14ee3586be67c0a414cfef9f43965b50f470b35a36001fd522bc84ee6ba6a3e
651a05665f3ad90197ccbfcfa2a6c7337097e62b9ac3d66f5b69caa87ee30018
33a48b36c740d468b3660b81a7c659879ddbd8fefdd55ac982da35cc5b09af84
routing
67c55c11ccca53244d5965651ad1596171d8978080052d6b6187f86b409cbc49
767391b8f036bb366084dd8feee928904f8a42ecc4ab9df46d908391f12418bb
ed6ab96fa368d63c6871718a7999d4c7c34021bc1a91f0abcd11c2f43e911810
c4936214c86d1379f6b729f89b7797d31f7f5b158c565f384be9556cd39735c9
1b168f906704b55b4cef7d2f2ee191632d1bffe895f670d55dd1c70dd0b97460
render
1817fbcf3251291d39607560f2e37964c4aec30835666de97f6168d8bcabf4e2
c58a31db39c9dbd87cca074749db7228f415af15c6b7490064a76b7c30a4e0f1
d717eec8aeb914137423335ae6270b8f41b2196a728245fabd781d76b57e2938
aa07a76d2c1b115bd853100c87043339b6b56d82802b59bf227059ad1352d009
77d934d8aa2257395678f3e98acf7026b0a6c7224ef27cca29210e783edaf40a
```

所有构建和探针均前台同步返回，无遗留本任务进程或持有资源；未枚举系统进程。R 保留原件、各组夹具、独立缓存、二进制与事件，A 另留两份 preparing 合成 JSON，待负责人验收后另行确认处理。共享树只回传本人两份文档，不提交、不修复、不接力。真实设备、配置、安装、发布、真实 SPL 与系统静音位置均未验证。

原件冻结标识 · FROZEN AS-039-VAL-001 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
