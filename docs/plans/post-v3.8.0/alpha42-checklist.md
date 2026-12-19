# v3.9.0 Alpha 4.2 · 旁路历史及恢复

[阶段](04-dsp.md) · [前版](alpha41-checklist.md) · [旁路专项](../../../Tests/AudioStageTests/BypassHistoryTests.swift)。基线 `245731f`，生产及回归 `99422ee`。安装状态以[当前流水](README.md)为准。

## 处理边界

- 保留原 35 ms 包络。尚未跳过 Wet 回调就反向，继续同一时间轴，自然尾音保留。首次实际跳过 Wet 时推进一次 epoch；下次进入各活动、候选或暂时闲置的卷积链都使旧历史失效，即使整分区、无积压也不例外。沿用按通道有效分区、短延迟预热和固定容量重置，不清整条频谱。Stereo 前瞻只在进入稳定旁路时清一次；Atmos 最终限制器始终推进，包括最后一段合法 Dry。未改调音或原生 Stereo 过渡策略。
- IOProc 通过已有事件通道交出停用的 Wet 链，控制面重置内建混音器、环绕延迟线、全通与滤波器，以及仍附着的已分配 AU 的瞬态状态。等待期间继续 Dry，不等锁、不调用 AU reset；完成后才允许淡入 Wet。停图后推进会话前收尾，同实例重挂保留待办，换实例不继承。不重载插件、不改 fullState 或 EQ 参数。若内建 mixer reset 报错，离散链走受保护折叠，内建 Stereo 不使用失效环绕支路。第三方 reset 无成功回执，不能承诺所有 AU 都响应、清干净或不阻塞主线程。

## L1 证据

- 旧版 48/96/192 kHz × Stereo L、Atmos R、LFE 的 16,384 帧回声，旁路 500×512 后恢复，9 组均复现；另复现环绕宿主延迟线残留。修复后旧峰值均小于 1e−6 且新信号有效；快速反切保留自然尾音。模拟 AU 先复现未重置及提前恢复，另捕获同实例重挂漏重置。100 次长短交替仅在真正中断时重置，覆盖迟到事件、重挂、替换、跨会话和未及时处理事件时持续 Dry。
- 纯内存 Apple AUDelay，96/512，125 ms、反馈 0、全 Wet。直接 AUAudioUnit 连接宿主 pull，旧回声小于 1e−6，重置前后新脉冲峰值差小于 1e−5，三个参数不变。未挂接的 AVAudioUnitDelay 节点探针最初返回 NoConnection，不作通过证据。内建离散及环绕空间 mixer 验证无旧尾音并能恢复；先送完 191 帧有效 Atmos Dry 再评估。未加载用户 ZL EQ、未播放或采集用户音乐。
- Release / ASan / TSan 各 118/118，16 suites；Surround 故障 24/24、staging 4/4、diff 检查通过。M5，macOS 27.2.1、Swift 6.4.2、arm64、minos 26.0 / SDK 27.2，26.5 SDK typecheck 通过，未验证 26 真机。WMO IR：processIO 中 semaphore_signal 静态点 5→6，Swift retain/release 各 2、bridge 各 1 不变；未见该函数直接调用 AudioUnitReset、Objective-C 派发或分配，非全链零 ARC 证明。
- 九套隔离 BRIR、48/96/192 三轮整分区向量与 Alpha 4.1 逐字节一致，17,367,040 bytes，SHA-256 `5d5bd3d047b22aee06bd42a7302e198c7bf4ad538bdf898db58eb7bbdc8dd14b`。同前版混合帧长对照 27 组最大差 5.31e−8。三轮主力 0/3210、固定 256/300/480/512 补充 0/4720 超预算。既有极短帧风险保留。
- Cinema Hall/Wide Full、16ch 前 12 路，无真实 AU。前两列为三轮各列最大 µs。旁路独立单轮每档 30 轮切换，稳定 Dry 600、恢复首块 30、其余切换 1440 回调，合计 0/6210 超预算。非整机功耗、真实 AU 或长期 HAL 结论。

| Hz / 帧 | 稳态 中位/P95/P99/最大 | 双链 中位/P95/P99/最大 | Dry P99 | 恢复首块最大 |
|---|---|---|---|---|
| 48000 / 256 | 112/229/386/393 | 184/229/271/271 | 10 | 16 |
| 96000 / 512 | 217/233/254/266 | 399/483/646/646 | 21 | 40 |
| 192000 / 512 | 352/412/454/483 | 664/811/885/896 | 26 | 39 |

## 交付准备

主工作区 `build/`，独立解包、比对和验签通过。ad-hoc，未公证、未发布。

- `candidates/AudioStage-v3.9.0-alpha4.2-arm64.zip`，390.0.5，SHA-256 `35de9614a5c8eca91ac5c934bec906712c80f938c9b8a9bcc795eb0a4853b9bc`，可执行 `0e4e580b87a37acaa25fbe54213761ef8ea0de0218508ac5123c49faee5f8b98`。
- 实际 Alpha 4.1 备份 `backups/AudioStage-v3.9.0-390.0.4-before-390alpha42.zip`，SHA-256 `9427bc17d32195c33057fbbb797b9f4c9ff9269e2ddb77b71cd758fe3acc5d6a`，可执行 `b8e96b67dabaac8fcbe367010ffa1c561147ec0689254941aea409d65ed537a1`。
