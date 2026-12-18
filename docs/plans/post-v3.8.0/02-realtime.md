# 02 · 实时资源生命周期与 Swift 6 并发

[总览](README.md) · 候选 A / v3.8.1 · 45–80 分钟 · **未开始** · 依赖 [01](01-safety.md)

目标：建立可证明的所有权、发布和回收顺序。以下是拟议协议，不要求照抄类名。路径基于 v3.8.0 `Sources/AudioStage/`。

## S2.1 先封堵运行中换资源 · P0-02

`App/AppController.swift:1572–1589,1887–1969,819–892` → `Audio/AudioPipelineCoordinator.swift:377–388,428–433`；`AU/AUPluginManager.swift:203–221` 与 `Audio/RealtimeRenderEngine.swift:949–990,1632–1643`。

外部变频 → `reconnectPipeline(preserveTapIfPossible: true)` → 目标仍运行时跳过 stop → `prepareActiveBRIRsWhileStopped` 先换强引用后换裸指针、`updateSampleRate` 释放 AU 渲染资源。源码存在危险时序，尚未在真机诱发 UAF。

- [ ] 先写假回调：取得旧引擎后暂停，控制面请求外部变频。暂停期间旧 BRIR、AU 实例、Render Block、Pull 上下文和缓冲区不能析构或 deallocate。
- [ ] 明确 `preserveTap` 仅指捕获对象；资源重配置必须来自已确认停机，或已禁止新进入且旧读者退出的静默窗口。淡出到零、IOProc 标志、函数名 `WhileStopped` 均不是证明。早期宁可先用可证明安全的停止路径。
- [ ] 收窄所有 `WhileStopped` 入口，控制面验证会话身份和独占令牌；重配实际格式、BRIR、AU、内置引擎后才能复用 Tap、启动并恢复。停机失败不可伪装为安全停机。

## S2.2 退役协议 · P0-03 / P2-02

`Audio/AudioPipelineCoordinator.swift:23–50,190–388,635–639,709–723,738–877`。现有 suspension 等待约 90+25 ms、切换等待约 90 ms、回调等待约 60 ms 起、Surround 延后约 120+100 ms。超时后仍可能执行修改或 release。一个“已进入回调”的计数也不能证明已完成旧对象最后一次读取。

**候选设计**：控制面唯一所有者 + 单渲染会话 + 有界预分配发布槽 + 退役确认。先验证同一会话不会并发/重叠调用，尤其是重启、服务恢复和旧 AU Pull 回调；不能证明时使用停机排空或覆盖所有读者的协议，不直接套单读者模型。

```mermaid
sequenceDiagram
    participant C as 控制面
    participant R as IOProc
    C->>C: 保活旧资源并完整构造候选
    C->>R: release 发布槽与版本
    R->>R: acquire 接收同一版本快照
    R->>R: 完成旧资源最后一次使用及交叉淡化
    R-->>C: release 确认旧版本退役
    C->>C: acquire 核对会话与版本后释放
```

| 必须证明 | 设计检查 |
|---|---|
| 发布一致性 | 同一个序号指向所有配套指针、格式、缓冲区；发布前强持有，读者退出前不可覆盖槽。多个独立 atomic 不是一致快照 |
| 最后一次使用 | 确认点在所有使用之后，包括双引擎淡化、早退、嵌套回调；不能在旧引擎仍参与混合时确认 |
| 隔离与复用 | 会话 ID + generation，跨重启不接受旧确认；防槽位复用混淆、连续换入及取消覆盖未完成请求 |
| 失联和超时 | 不释放、不强行执行 body；保活并合并待处理目标，必要时安全停机。积压有界，不能无限积累退役对象，也不在 RT 等待 |
| 停止及析构 | `AudioDeviceStop`、销毁 IOProc/Tap/Aggregate 的结果由非 RT 核对；证明不会再进且已排空再销毁上下文。错误路径同样受约束 |

- [ ] 覆盖 Music/Atmos BRIR、Surround、Discrete HRTF、AU 所有者与 block、IOProc refCon 和共享 scratch。每类列出 owner、发布点、末次使用、回收点、故障出口。
- [ ] 生命周期只有一个控制入口；不能让 `runSerialized` 外的 stop/start/setter 绕过协议。下一阶段的路由事务复用此边界。

## S2.3 实际 Release 路径审计 · P1-01

`Audio/RealtimeRenderEngine.swift:722–737,821,1183,1453–1463,1632–1644,1798–1821,1921–1924`；`Audio/MIMOConvolverEngine.swift:112–113,152,642–668,716–723`；`Audio/Discrete71HRTFEngine.swift:481–490`；`Audio/SurroundHRTFEngine.swift:593–610`。

- [ ] `fdlDecayCountdown` 考虑改独占固定容量存储；`fifoSpeakerMask` 候选 `UInt16`。保留边界检查和初始化证明。检查优化后 `swift_beginAccess`、唯一性检查、COW 慢路径是否可达。
- [ ] 核对 `takeUnretainedValue`、`[unowned self]`、Pull 与 HRTF bus 回调产生的 retain/release；先保活再消除可避免的引用提升。不得通过悬空指针或 unchecked 声明换取更干净的 IR。
- [ ] 检查 `swift_getObjectType`、Dispatch Source 通知路径、桥接、闭包捕获及 MainActor 隐式检查；评估用预分配原子邮箱上报错误/Guard。不得在 RT 发 Task、读 AU 属性或动态创建 block。不能为消除唤醒而新增永久高频轮询。
- [ ] 区分“IR 中有条件路径”“稳定运行命中”“第三方 AU 内部行为”。按 [验证页](validation.md) 记录证据与未覆盖路径，不把编译通过当成无分配证明。

## A 里程碑验收

- [ ] 用确定性暂停点测试：读旧指针后、淡化中、确认前、销毁前；控制面超时、取消、停机失败、旧会话迟到确认均不得提前释放。
- [ ] 连续切换至少 1,000 次作为压力目标，记录创建/退役/存活计数；结束无残留、无并发资源释放。检查无信号、停止回调、AU 长阻塞和服务重启。危险时序使用测试替身，不锁住生产 IOProc。
- [ ] [回归与风险清单](validation.md) 回填。明确 B 阶段仍未解决的路由、ABL、旁路及过载问题；候选 A 不等于批准公开发布。

下一阶段：[03 · 路由与状态机](03-routing.md)
