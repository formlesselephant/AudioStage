# AS-039-VAL-007 r1 · DSP 时间轴与空间历史

固定对象 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`。本轮无声合成 E3，源码定位 E2。两个独立组各一次前台执行，每个场景从新初态做两遍；不是两次进程启动。结果不是产品验收或听感裁决。

**复现**：等率 IR 缺关键路仍加载且对应输入静默；相同输入切换时整块后路漏喂；Nearfield 静默后切回重现旧标记。另有半样本移位相对指定 Nyquist 约定的数值差异。**给定条件未复现**：非整分区时间轴错位、同引擎淡化越界误差、96 kHz 指定延迟不符。**无法验证**：真实文件与转换器、真实 AU/硬件、自然素材发生率、整链 Bypass 恢复、听感与产品接收策略。

## 证据索引与分母

`R=/private/tmp/AS-039-VAL-007-r1-44316a7`；T、S 分别为 `timeline/out/events.txt`、`spatial/out/events.txt`，行号从 1，样本从 0。下表引用第一遍，第二遍 T 加 59、S 加 229；逐行核对除 trial 编号外完全相同（T 1–59/60–118，S 1–229/230–458）。所有统计 bad=0，输出保护哨兵、ABL 长度与有限值检查未中断。`first` 为达到阈值的首样本，−1 表示未达；相对零的比较用于测非静默，不是失败计数。每项下述结果均 2/2。没有超时、编译失败、跳过、重跑或新增测试发现。

## 1 · 已加载但关键路无输出

S 2–141。96 kHz/512，逐次新建内存 BRIR、引擎和图；22 路固定离散 12 输入、曲目提示开、无内置引擎，4 路固定双输入 Nearfield。预热 12 块零，单路第 0 帧 +0.125，再两块零，每耳 1536 帧。每遍 2×2 + 2×12 = 28 次加载与脉冲，共 56 次，全部接收。每图 15 次所选入口、另一入口 0 次，离散为 live、无 fold。结果取最终交错双耳 ABL，不用 active 标记替代声音证据。

| 输入 | 完整对照行、左右峰 | 缺失组行、左右峰 | 首达 |
|---|---|---|---|
| 4 路右输入 1 | S7–11，0 / 0.125 | S17–21，0 / 0 | 191 → 无 |
| 22 路 C 输入 2 | S32–36，0.125 / 0 | S92–96，0 / 0 | 191 → 无 |

4 路左输入 S2–6、12–16 保持 0.125；22 路其余 11 个输入均仍有至少一耳非零，含独立 LFE。两处缺失均指保留通道数但目标双耳 IR 全零，不是少报文件通道数。完整对照指每个扬声器至少一耳有能量，非真实双耳声场。

E2：BRIRLibrary 403–417、472–518、565–577、985–1018 按格式映射、按扬声器任一耳有能量激活，整体 maxLen 非零即可越过静音拒绝点；MIMOConvolverEngine 431–441、567–580、774–784 跳过非活动扬声器。RealtimeRenderEngine 847、1472、1781、1961、2440 串起 processIO、原引擎与输出。仅说明该加载入口和图在这些条件下丢路，不推断上层导入或应否拒收。

## 2 · 相同衰减，整块与分块不同

S142–187。48 kHz，普通 Surround 4.0，宽化、Focus、旁路关，仅后路有 IR；32768 帧零预热，左右反相 8192 帧，随后 8192 帧零。比较 8192 与 16×512，尾段亦按各自块长；每耳每图 16384 帧。调度 0、限幅 95、IR 起点 0。两图初值均 0.49999142、掩码 99。大块首回调结束增益 0、掩码 3；小块到偏移 5632 仍为 99，6144 才变 3。大块两耳全零。

| 耳 | 首差 ABL / 扣 95 | 两图最大差及位置 | 大块对参考最大误差 | 小块对参考最大误差 |
|---|---|---|---|---|
| L | 248 / 153 | 0.023570506 @258 | 0.023570945 | 6.996e−7 |
| R | 296 / 201 | 0.013553689 @306 | 0.013553948 | 4.414e−7 |

小块不等于完全准确，但全段低于 2e−6。大块的非零参考整路消失，不能用 FFT 舍入解释。MIMOConvolverEngine 458–465、488–505 在逐样本写后路后按**块末**增益决定整块掩码；533、668–678、774–784 未喂路改用零或跳过。两图同样输入且仅块长不同；不外推到每种 IR 或设备实际回调尺寸。

## 3 · 旧 Side 标记在切回时出现

S188–229。96 kHz/512，同图不旁路，Focus 关，零预热 64 块，Surround 4.0 → Nearfield，第 25 块尾相反两耳标记，随后 40 块零，切回收 6 块。每遍四个独立初态。第 25 块前后后路增益 1.1656167e−5 → 0，标记块未走快捷；随后快捷计数增加 40，静默 20480 帧每耳峰 0。左低通状态从 −2.5038275e−5 降为 0。返回掩码 99，调度 0、限幅 191。

| 组 | 双耳首达 | 双耳峰值 | 证据 |
|---|---|---|---|
| 无标记 | 无 | 0 / 0 | S188–196 |
| 旧标记 | 495 / 591 | 0.017492302 / 0.013805805 | S197–207 |
| 旧标记后显式 reset | 无 | 0 / 0 | S208–218 |
| 切回后新标记 | 1007 / 1103 | 0.038122367 / 0.025668664 | S219–229 |

每耳 3072 帧，旧标记相对无标记和持续推进解析参考均显著超过 1e−6；新标记对参考最大误差 4.285e−7 / 2.869e−7。旧标记首达恰为 509−512+307/403+191，新标记晚整整 512 帧。MIMOConvolverEngine 35–45、419–442、488–489、925–928：快捷仍推进低通，但不调用后路短延迟的 process；切回才继续读。短 IR 仅第 0 样本非零，静默远超 128 帧 IR、分区、短延迟和限幅延迟；低通已归零、reset 对照消失、时点匹配共同支持短延迟历史停滞，而非正常卷积尾。reset 是整体状态对照，非单变量清空某个环；持续推进是独立数学参考，非改写生产分支。与第 2 项单块漏喂、整链 Bypass 分开。

## 4 · 时间轴与移位

T2–44。每遍每行左右各 39600 帧，输入 132×300；独立 `(300*n)%512, n=0..<128` 得 128 个不同余数、最大 508。生产调度只给被测端，参考用枚举最大值。双路逐帧与 Double 单抽头卷积比，首达差均 0 帧，均无 ≥2e−6 样本。

| 路径 | 调度 + IR + AU + limiter → 首达 | 两耳最大误差上界 | 行 |
|---|---|---|---|
| 176400 直调单位 IR | 508 + 0 + 0 + 0 → 508 | 5.216e−8 | T3–8 |
| 176400 同构、等延迟交叉淡化 | 508 + 0 + 0 + 352 → 860 | 5.030e−8 | T9–16 |
| 176400 不淡化 | 同上 | 5.216e−8 | T17–23 |
| 96000 房图 | 508 + 0 + 0 + 191 → 699 | 5.216e−8 | T24–30 |
| 96000 房图推迟 IR | 508 + 17 + 0 + 191 → 716 | 4.843e−8 | T31–37 |
| 96000 稳态 Stereo Dry | 配置仍为 508/191，但两引擎调用均 0 → 0 | 0 | T38–44 |

AU 为空而非测得某插件零延迟。图预热 40 块，淡化在测试偏移 3900 开始，原/新调用含预热 82/119，进度由 0 经中间值到 1，完成标记真，新引擎 508。覆盖全段混合，不含控制端 commit 后退役。定位 PartitionSchedule 3–19、RealtimeRenderEngine 654–668、704–718、1890–1961、LookaheadPeakLimiter 82–95。

T45–59：直调中心校准使用的 fractionalShiftFFT，96 点、位置 40 单位脉冲。实值共轭参考 N=256，DC 保留，Nyquist 取实部 cos(πs)，非整数生产 FFT 256，整数生产直接搬移。下列为截取 96 点的误差均值，非全 FFT 的 DC 测量。

| s | 最大绝对差 | 交替残差均值 | DC 残差均值 |
|---|---:|---:|---:|
| 2 | 8.39e−16 | 1.82e−17 | 1.63e−17 |
| +0.5 | 0.003906266 | 0.00390624984 | −2.10e−10 |
| 1.99999 | 1.49e−8 | 6.93e−11 | −1.92e−10 |
| 2.00001 | 2.38e−8 | −4.30e−10 | 3.29e−10 |
| −0.5 | 0.003906270 | 0.00390625000 | 3.73e−11 |

BRIRLibrary 655–656、692–693、819–896：实 FFT 打包第零槽含 DC/Nyquist，863 仅旋转 1..<half；半样本参考将 Nyquist 投影至约 0，原件保留，差符合 +1/256 交替项，首差 0。此为约定差异，不等于完整校准必然产生相同偏差。

## 最小复建与边界

从 C 的 `Sources/AudioStage/` 按 [STATUS](STATUS.md) 摘要逐文件 `git show`、二次 `cmp`。按以下顺序拼入两组各自的 UnderTest（行号闭区间，未列方法不拼）：Persistence/PreferencesStore 1–34、72–128；Audio 下 RenderLifetime 全，TapInputLayout 1–50 补右花括号，AUOutputSafety 1–7、14–71，PartitionSchedule、LookaheadPeakLimiter 全，BRIRLibrary 1、3–212、390–395、403–417、472–1033、1092–1121，MIMOConvolverEngine 全，RealtimeRenderEngine 1–825、846–2520。差异：

- loadAndPrepare 在 preset 后加 `file: MemoryIR`，其 fileFormat 返回自身，sampleRate 与目标相同，channelCount 与 length 从数组取；417 后 `let rawChannels = file.channels.map { Array($0.prefix(maxReadFrames)) }`，1033 后异率直接中止；819 仅去 private。无文件、目录发现或转换器。URL 仅 `urn:synthetic:ir` 标识。
- MIMO 低通增加只读 state 出口；读 currentRearGain、bassCrossL 状态；433 后累计 fastCalls，532 后累计 stereoCalls 并记录 activeMask，565 后累计 atmosCalls。渲染器读 graphDelay、peakLimiter.latencyFrames、musicBRIRCrossfadeProgress，两个遥测时钟替为 UInt64(0)，不注册设备。未改判定或增益。
- Fakes 用 RenderEvents 8–9、28、35 的签名，post 仅准 multichannel，listen 中止；Discrete71、Surround 类型仅满足调用签名，任何访问中止，不构造真混音器。未加 unchecked。Probe 只接受本组名与绝对本组 state 两参数，循环两次。无业务 IO、defaults、AU block、异步任务、屏障或后台工作。

最小输入代码（Swift，`missing = -1` 表示完整，`rear` 只用于第 2、3 项，`lag` 默认 0）：

```swift
var a = Array(repeating: [Float](repeating: 0, count: 128), count: count)
for k in 0..<(count/2) where k != missing {
    if rear && k != 5 && k != 6 { continue }
    a[2*k + (k == 1 || k == 6 ? 1 : 0)][lag] = k == 6 ? 0.625 : 1
}
func signal(_ n: Int, _ seed: UInt32) -> [Float] {
    var v = seed
    return (0..<n).map { _ in
        v = v &* 1664525 &+ 1013904223
        return Float(Int(v >> 16)-32768)/524288
    }
}
```

构造匹配格式 preset、`.full`、autoLevel=false，原 loadAndPrepare → MIMOConvolverEngine(prepared:)。新 RealtimeRenderEngine 的 gate.close、advanceSession，configureInput 单交错缓冲 `aggregate:[UInt32(channels)], physical:[], planar:false`；设模式、Focus/宽化关、旁路仅 Dry，setDiscreteAtmosMode(active:mc,builtInEngine:nil)、isAtmosTrackHintActive=mc，再 setSampleRate、setAtmosBRIREngine 或 setMusicBRIREngine、configureSchedule(fixedFrames:n)、isActive=true、gate.open。每块调用：

```swift
var t = AudioTimeStamp()
let status = e.processIO(inNow:&t, inInputData:&src, outOutputData:&dst, session:e.gate.session)
```

src 单 ABL 交错 Float32，2 或 12 通道，dst 单 ABL 双通道 8n 字节，NaN 预填、首尾外哨兵 ±123；关闭门确认 drained。直调单位 IR 用原 configureSchedulingDelay 和 renderStereo(modeRaw:1,wideEnvelopment:false)，每耳 300 帧外各留值 9。时间轴种子 17/925，参考 `Float(Double(x[i-delay]))`，前置零；位移参考 `p=2π(i−40−s)/256`，`(1+cos(128p)+2Σ[k=1..127]cos(kp))/256`。

后路参考：种子 71，右为左取负。Double 低通 `a=exp(−2π200/rate)`、`low += (1−a)*(x−low)`，Side 为 `x−low`。48k 每耳取延迟 153/201 的 Side，乘 `0.5 exp(−(i+1)/576)`（低于 1e−5 归零）与 1/−0.625，再延 95。96k 左标记 509/510 为 +0.15/−0.15，右反号，衰减末块 `ceil(log(50000)*1152/512)`，旧标记相对切回起点 `509−41*512`，新标记为 509。持续推进按 `h[j]=δ[j]−(1−a)a^j`（j<0 为零）卷积，延迟 307/403，乘 `0.5*(1−exp(−(i+1)/1152))` 与相同耳系数，再延 191。reset 组在切回前关门、确认 drained、原 m.resetState、开门。

## 执行与摘要

按[执行合同](../../VAL_EXECUTION.md)唯一 LOAD-2 命令，A 槽先 timeline 后 spatial，D=R/组，`xcrun --sdk macosx --show-sdk-path`，`env -i`、独立 home/tmp/cache，`swiftc -parse-as-library -swift-version 6 -O -j 1 -sdk "$SDK" -target arm64-apple-macosx26.0 -module-cache-path "$D/cache" src/UnderTest.swift src/Fakes.swift src/Probe.swift -o out/probe`。分别先 `nm -u`、`otool -L`：音频相关为 Swift 内存 ABL 分配、指针及集合访问；Accelerate 为 DFT/向量，Foundation 为标识和错误，弱链接覆盖层非设备调用；未见无法解释的音频、配置、写文件或进程入口。之后分别净环境 `"$D/out/probe" "$G" "$D/state" > "$D/out/events.txt"`。未访问安装、真实配置、私人数据或设备。

SHA-256（原始导出见状态，以下为实际运行的源和产物）：

```text
dccf08462bd7baaff02c56395560b2bddde696e95a02223ba00ab3137fe6ee5a both/src/UnderTest.swift
35c084a6b5924e491fa96cb0d335540aa769543e4d0865b7dd84770c6b38dee0 both/src/Fakes.swift
00f56f001df9be01a8ad9cf4a32d2124e503cbcb725bc740551e323ed4b6ec60 timeline/src/Probe.swift
cd61794755cfcd16668985b2dfb20faf14ae74586bbf600ffd29d2e9a056367c timeline/out/probe
3b185a8ce209e8e938e7750724cadc30c80b5d290698c54c47a0a9516b770fa7 timeline/out/events.txt
d2c2f2107b47235a33c12a6f0fb07df8296734d5a818543d99bcb384598823d6 spatial/src/Probe.swift
4bb48eeb3af17b0c57c5cd7a802181c724a8bc0c1bc64b0b77957d76a54e7732 spatial/out/probe
65081373c6bc9763b3e2028d9e9e53244685aa3b89fd34fb31ae714003d6366a spatial/out/events.txt
```

两组 state 空，out 各仅 probe、events.txt，原件与三源摘要未变，限定生产和测试路径差异为空。本人前台命令均结束，A 槽已释放，无等待者或在途任务。R 保留至负责人验收后另行确认；未改生产、索引或共享计划。

FROZEN AS-039-VAL-007 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
