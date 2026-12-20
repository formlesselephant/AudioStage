# AS-039-DEV-019 r1 · P05 Match 发布一致性

D development/v3.9.0 `56b5d7174ddad049e2f6c029f19ff8ced97cc611`，合同基线至 HEAD、索引、工作区限定路径无差异。W AudioStage-g0d-dev-019 / rc3/g0d-dev-019，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`，共库、树与模板吻合，初始干净无缓存。

**结论：E3 隔离红测。** 两轮各 13 个新引擎。单套单测试 6 个 issue，首错第 1 轮 prefix=1，MatchPublicationTests.swift:52。两次中间读各 2/2 返回混组；真实 processIO 内同步重开窗 2/2 收到了旧回调。非夹具失败。没有业务修复。

## 预注册与结果

先记 STATUS 再读参考测试。E2：RealtimeRenderEngine.swift 原 1562–1564 的三个写分别抽为 final 类内部 @inline(__always) 具体方法，仍按 dry、wet、peak 就地传 Float、取 bitPattern、私有原子 relaxed store；不改取值时点、判断、读、reset、旧票、公式或 gate。无新增 RT 状态、分配、锁或回调。非优化 IR 或性能证明。

E3：每次 begin 后完整 A=(.125,.25,.5)，再分步写 B=(.5,.125,1)。用每倍 6.020600 dB 独算，双字段容差 0.0001 dB。中间只能 nil 或完整 A/B，两个预造错组两轮均被判别器排除。日志为实际 finish 的 delta、raw peak，单位 dB：

| B 写数 | 两轮相同结果 | 判定 |
|---|---|---|
|0|6.0206003, -6.0206003|A 2/2|
|1|-6.0206003, -6.0206003|B dry + A wet/peak，错 2/2|
|2|-12.041201, -6.0206003|B RMS + A peak，错 2/2|
|3|-12.041201, 0|B 2/2|

空窗、完整 A 取消、dry NaN、wet +Inf、peak +Inf 各 2/2 nil；全部 34 次首次消费后再取均 nil。仅分步复用写原语，不证明特定累计序列实际生成 A→B、并发发生率或全部内存序。

E3：96 kHz、512 帧双声道，16 块恒值预热，正常 gate 进入。C 第 869 行读 active，1133 行已有 AU 调用点用同步假 pull 块切窗，1481 行仍用入口快照，1545 起可消费新 reset 并写旧数据。每次探针恰调用一次，返回 noErr、无 AU fault、输出全块 .125、关门排空均通过。稳态 2/2 (0,-18.0618)；只取消、入口 inactive 再 begin 各 2/2 nil；入口 active 后 cancel+begin 未有新块即 finish，2/2 非 nil (0,-18.0618)，违反新窗隔离（第 123 行）。移除假块、.25 预热后另起正常窗 8/8 (0,-12.041201)。这是单线程重入构造，不是真 HAL/AU 并发或直接观察原子读。

E2 宿主：AppController.swift:449–457 按 0 dB 起点、clamp 前，A 取 -6.0206，B 峰限取 -3.5，两种错组均可能取 +2.5206。宿主最小契约：只接受当前仍有效请求、同窗完整有限的单次结果；取消、替换、迟到或无法确认一致时不得写增益，旧请求不得消费或取消新窗。仅结果二元组不能识别来源。未执行宿主、配置写入或实际限峰，未证明实际写入或听感。

## 复现与保留

W 内前台 LOAD-2 C，umask 077，排他建立并核实合同八目录。实际命令为 `SUITE=MatchPublicationTests` 后逐字执行 D `docs/tasks/RC3_G0D_RULES.md`「计算窗口与唯一构建命令」完整代码块（含 W/B/SDK、env -i、隔离路径、插件和链接参数），核心 `swift test -c release -j 1`，仅该过滤器，run-1.log，退出 1，未重试。无外包；链接器提示 CLT 两类搜索目录缺失，构建完成，发现并执行 1/1 点名测试。未运行旧测试、应用、真实服务或设备。未注册事件监听，前台结束，C 已释放，无在途资源。

W `git --no-optional-locks diff --check HEAD` 退出 0，已核实际差异及新文件行尾；status 仅下列 M、??，日志在隔离缓存。SHA-256：

- M `Sources/AudioStage/Audio/RealtimeRenderEngine.swift` `12b3f130210ffb9c0dd3c86f3149a00db041a99d5de09f1943f1162793864648`
- ?? `Tests/AudioStageTests/MatchPublicationTests.swift` `a91474fb4873d9950734faa5a82906c963650cff33a47dc827ea872e6fba43ce`
- `.build/g0d/evidence/run-1.log` `380be25795f12fb4a3f4b9d85e005dd994a6760ac996c97ed0dfd61df7ea2e63`

回退：不集成上述两文件即可保留 C；W、日志原地保留供 LEAD 审核，未暂存、提交或清理。

FROZEN AS-039-DEV-019 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46
