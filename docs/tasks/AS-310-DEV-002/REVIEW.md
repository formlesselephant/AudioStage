# A1b 首关 · Blocked，禁止集成

`fe3fb66`，AS-310-DEV-002 r1。[范围](BRIEF.md)。已停止 LOAD-2；未改生产、未合入红测、未放音、未启动应用或访问用户配置。RC 4 未替换。T090 两条告警仍开放，静态反例经主会话离线复现；T091 宿主盘点已复核。没有真实 AU 发生率、真实设备或听感结论。

## 原始证据

工作树根 `active/v310/AS-310-DEV-002-r1`，分支 `v310/a1b-gate-r1`。保留未提交 `Tests/AudioStageTests/FinalOutputTests.swift`（最终 SHA-256 `9df7d9d46fa7cdb96d73fb856b4a5528a0bb12aeda0123b900df5fffa8313d31`）、`.build/evidence/first.patch` 和原始日志。INT 仅 `swift test -c release -j 1 --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` 加下列单项 filter，独立 `.build/tmp` 和 `.build/home`。不要把故障向量发送到真实播放链。

- E3 `AudioStageTests\.FinalOutputTests/presetFaultBlockAndImmediateSuccessor`，`gate.log` SHA-256 `454120d71e12e8b47fc70289dcc9ce48ba89738d1b87346ca42cd1a5bf591d2c`。48/96/192 kHz × 2/16 输入 × 6 种注入共 36 组合；16 路此轮仅激励前两路。返回错误、NaN、±Inf、不先 pull 的半写未触发断言。末帧 1e20 连续两块，6 组合各有未标错、次块非零、恢复第六块末值未回基线，共 18 条失败。次块非零本身不证明重放，恢复检查也不能区分正常 limiter 释放。首轮未测得超过对照的峰值。
- E3 `AudioStageTests\.FinalOutputTests/presetTransientSequences`，`seq.log` SHA-256 `67f478b9ebed55039ee3f92deb0ab8a7abbc5fffd9bf0f2618f0a63ff181f31c`。48/96/192 kHz 分别 256/512/1024 帧。2 路或 16 路，后一种额外激励第 3 路，断言实际多声道标志。模拟前级 ×1/8，预热 48 块，比较两块所有样本与同条件健康峰值。12 组合共 18 条相对峰值断言失败，绝对峰值上限 0.891252 与有限性未失败。不是 18 次真实故障。

| 假 AU 序列 | Stereo 健康 → 故障 → 次块峰值 | 多声道同序列 | 判定 |
|---|---|---|---|
| pull 整块到输出，只有前半乘 1/8，合法头、noErr，下一块恢复 | 0.0625 → 0.5 → 0.5 | 约 0.10669 → 0.85355 → 0.85355 | 6 组合两块均达健康峰值 8 倍，约 +18.06 dB。次块包含合法延迟传出的未校准信号，不指称旧缓冲重放。 |
| 右末帧 1e12 且 noErr，下一块报错 | 0.0625 → 0.0625 → 0.88876 至 0.89125 | 约 0.10669 → 0.10669 → 0.88876 至 0.89125 | 6 组合次块超健康峰值。故障块本身未标错，延迟与末样本淡出各自贡献未单独测量。 |

## 静态边界与停点

E2 `RealtimeRenderEngine.setupPullInputBlock` 可将输入复制到输出面，调用前清零不能阻止本块未处理后缀。`AUOutputSafety.finish` 对合法头只查有限性，将末样本保留给失效淡出。`AppController` 的渲染报错与显式 None、组件失效是不同路径。正常透明处理也可能原样输出，不能靠音频相等、一次峰值跳变或宿主开关普遍推断插件损坏。

建议先独立处理可确定的异常值与可信历史边界，保留正常信号、limiter 参数、原生旁路。另做只离线的部分处理与合法直通对照，明确能保证的范围；会改变正常听感或 AU 兼容性的办法先交用户。不能因其中一项修好就放行。T090 保持待核，整改后对最终改动和测试判据另做非作者复核。