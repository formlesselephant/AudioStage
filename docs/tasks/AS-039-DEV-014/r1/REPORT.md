# AS-039-DEV-014 r1 · P01 待机与同路由镜像

**LOAD-1，E2 静态推导，未编译、未运行。** C 没有下述注入接口；草案不是当前可编译用例。没有红测、退出码、实测数值、构建目录或日志。建议先批准只改变依赖取得方式的接缝，再单独授权复验；不要把修复一起放进首次复验。

- D `development/v3.9.0` HEAD `58864582b70764a8e8d0a6b9343a6db02f8a04e5`。C `717149b7f4c4d73fcec53e1f54248f88bdb13787` 唯一父 `4cb1a1b22c89e5ed9cce7bf2754654192d2edae8`，仅 A `Tests/AudioStageTests/IsolatedFixture.swift`；Sources `2e0a42f0eb281ba95921d8713c0eedb630608661`，Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`，模板 `d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07` 为 3.8.0/1，非制品。
- W `AudioStage-g0b-014`，共库、`rc3/g0b-014`、HEAD=C，初始净。`git --no-optional-locks diff --name-status HEAD` 空，`git --no-optional-locks status -sb -uall` 仅 `?? Tests/AudioStageTests/StandbyProtectionBoundaryTests.swift`，已复读全文，`shasum -a 256` = `9730176571eb531455488af218de208c044bcbd54d4fa6ae06040de9a0530773`。D `diff --name-status 4cb1a1b HEAD` 和 `status -sb -uall` 限 Sources Tests Scripts Tools Resources Package.swift 无变化。未暂存、未提交。下列生产行号相对 C 的 `Sources/AudioStage`。

## 先看哪条断言

1. `standbyDeadlinePreservesUnresolvedProtection` 草案 118–231。`App/AppController.swift:1463–1504` 只检查设置、睡眠、活动、运行态、取消与路由版本；`1494` 请求非保留 transition。`Audio/AudioPipelineCoordinator.swift:239–258` 在 finish **之前**调用 `144–162`，依次 pause、排空、unregister、destroyAggregate、destroyTap。`Audio/ProcessTapManager.swift:54–58,73` 的 `.muted` 所有权系于 Tap 存续。`AppController:545–548` 要保留静音 Tap，但首信号前或弹窗未同意不阻挡上述路径。假定同一已启用路由、不睡眠、无其他活动、无抢占且 HAL 成功，预测首个目标 beforeSignal 在 **216** 期望 `[]` 却见 `[pause, unregister, aggregate, tap]`；后续 target=nil、receipt=true、待机提交。票没变不等于仍拦截。只在 finish 检查已太迟。
2. `sameRouteReseedPreservesQueuedReductions` 草案 233 起。`AppController:533–540` 两次验证之间 `Audio/VirtualReceiverManager.swift:116–129` 拆监听并从物理重播种，`318–346` 旧代会被拒绝。`Audio/OutputControls.swift:145–156,111–135` seed 不是 reductionsOnly；假设同 UID/ID、主控可读写、无量化。首次同值 seed 后用户改虚拟端；早投递经 `159–189` 先降物理或静音，重播种无写。晚投递预测 **264** 期望仅 `(7,volume,0.05)` 却见 `(8,volume,0.60)`，或期望 `(7,mute,1)` 却见 `(8,mute,0)`；旧代随后无权补救。写序列记录所有尝试，用户外部赋值不计；再读双端，防止先抬后降伪通过。两方法可独立调度，不声称跨方法首败次序。

## 分母、反证与汇合

- 计划 10×2=20 份独立待机初态。先已验证、不可读但明确允许、29 秒恢复，各两份；均真实启动 FakeHAL 图、排 30 秒，29 秒无调用。恢复必须取消；其余到点必须触发且重新取活动（200–201），不是把计时禁掉。授权对照 207–209 要求完整停图序列、true 回执、真实 isStandbyActive 与 reconnect 请求；截断在 reconnect 外部副作用前，不声称已执行 `1950–2086` 第二轮配置或图状态为 `.standby`。
- 首信号前、弹窗未答、拒绝、关窗各两份；前三次读失败由真校验循环驱动，未见信号时没有弹窗票。核会话、待验位、阻止票、注册与 Tap、合成 PCM 零输出。未答且保持运行时再同票允许，手动送下一次空闲更新，60 秒应正常停机；不声称授权主动重排。另有允许后 pause 抛错两份（仅 pause，图 inactive、注册/聚合/Tap 留存，error、false、无提交，收到一次释放请求而非实际切路由），29 秒同设备重启使 revision 过期两份（false、无停图），换票后旧弹窗同意两份（新票仍阻止）。换票直接用 `PreferencesStore` 和 `armVolumeCheck` 构造，不覆盖完整拔插或面板对象生命周期。`Persistence/PreferencesStore.swift:254–288` 才管理会话；夹具不代判。
- 镜像 2 控件×早晚×2=8 份独立初态，先早后晚；同路由两次 finish 替换监听，另用从未缓存的 .02 在同一时刻先送旧代再送新代，前者零增量，后者恰一次物理写，mute 保持。只测换代前已落在虚拟属性上的变化，不含换代中途新写、设备量化、部分声道、初次接管陈旧滑块或真实 HAL 调度。
- 参考 `Tests/AudioStageTests/RenderLifetimeTests.swift:15–40` 原 FakeHAL（currentTarget 是 Tap 存续代理，不等于实测 muteBehavior），`RouteVolumeIntegrationTests.swift:7–21,84–104` 合成帧与票，`SafetyTests.swift:286–313` 直接 mirror 对照不覆盖管理器换代。无 RT hook；手动喂现有 processIO 后调用控制侧检查体，不注册真实信号监听，不测消息派送。未来须确认未装 handler 时票仍可消费、无异步遗留；对照不成立、漏触发、编译/过滤失败均非目标红测。计划 28 份，本轮执行 0；后续只点名 `StandbyProtectionBoundaryTests`，实际分母按到达断言计，不把中断算通过。
- `advance` 直接 await 到期体，transition 经 `AudioPipelineCoordinator:270–284` 等待串行 job；检查体直接 await，假重试、淡出不等待；捕获的回复与通知主线程同步送达，弱持有 owner。每份 defer 取消计时、撤销注错、停图查 drain 或恢复假路由移除监听；不靠 sleep、轮询、后台任务。未接触设备、配置、外网、AU。LOAD-1 已结束，无计算窗口或进程在途。回退即不纳入草案，保留 W 供核验。

## 最小接缝提案，全部待批，未修改生产

保留所有原有判断与业务调用顺序。以下协议均 internal，除存储及既有 OutputControlIO 外均 `@MainActor`。生产照旧走 live；注入路径不得以 nil 结果回退 live。草案私有替身给出各协议的完整方法实现。

1. `Persistence/PreferencesStore.swift:173,199` `init(defaults: UserDefaults = .standard, initializationCeiling: Float = 0.66)` → `init(defaults: any PreferencesBacking = UserDefaults.standard, initializationCeiling: Float = 0.66)`，字段同改。`PreferencesBacking` 仅草案 Memory 的八个方法（object/stringArray/string/bool/float/data/set/removeObject，签名同 14–21），UserDefaults 适配；原 `AppController:17` live 构造不变。测试只传 Memory，不能用 suite。
2. `Audio/AudioPipelineCoordinator.swift:47` `init(renderEngine: RealtimeRenderEngine = RealtimeRenderEngine(), hardware: any PipelineHardware = HALPipelineHardware())` → 末尾追加 `fadeWait: (@MainActor () async -> Void)? = nil`。`transition` 签名不变；`246` 仍进 `private func waitForMasterFadeOut() async`，`262` 请求后仅替换 263–266 等待段，非 nil 则 await 注入闭包返回。不能替换 transition、stop、排空或结果。无渲染线程改动。
3. `AppController:17–46` 隐式 `init()` → 保留 live `convenience init()`，新增 `init(preferences: PreferencesStore, pipeline: AudioPipelineCoordinator, virtualReceiver: VirtualReceiverManager, effects: any StandbyEffects)`。三依赖不再先构造默认实例，其他未用的 eager 外部服务如 stateStore、brirLibrary、streamObserver、sampleRateController 延迟到 live 使用；不调 start/shutdown。live effects 可用弱 owner 绑定。`private var blockedVolumeTicket: UInt64?`、`private var isStandbyActive: Bool` → `private(set)` 同型，仅观察。
4. `AppController:360,1436,1463,1507` `private func updateStandbySchedule(for activity: (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool))`、`private func cancelStandbyTimer()` → 同签名 internal。`standbyTimerTask: Task<Void,Never>?` → `cancelDeadline: (@MainActor () -> Void)?` 同样判重、取消、清空。`1480–1485` 交 `schedule(seconds:fire:)`，live 保留 Task.sleep、取消与弱引用，fire 为原 1486–1503，仍在 AppController 捕获 deadlineRevision 和执行 transition；1490/1496 的进程活动查询改为 `outputting()`，1498 `reconnectPipeline()` → `effects.reconnect(standby: isStandbyActive)`，live 转回原调用；await 返回后 `receipt(finished)` 只观察，live 空操作；1501–02 转 `releaseReceiver()` / `refresh()`。假时钟只存到期闭包，不根据保护票或活动裁决。
5. `AppController:121,521` `private func confirmFirstSignal(_ ticket: UInt64)` 保持原入口与任务取消，把 525–548 抽成 `func checkFirstSignal(_ ticket: UInt64) async` 供同一任务与测试 await；保留弱引用/失效检查。527 等待→`retry()`，live 20 ms。531/1035/1049 的 `OutputControls(id:uid:)` → `OutputControls(id:uid:io:)` 传 manager 的 ports.io。`private func showVolumeWarning()`、`private func allowUnverifiedOutput(ticket: UInt64, device: OutputDeviceInfo)` 保留签名。1027–1045 把主队列展示调度与 panel 交给 effects（live 延后呈现并在展示前复核原 guard，假同步）；共同回复闭包仅 `reply == true` 调用原 allow，false 与 nil 分别模拟拒绝与关闭，未答不调用。原 Bool 面板若不区分关闭，不据此推断真实 UI 事件。548/1058 UI 刷新由 effects 代理，live 保留原 rebuild 参数，假无操作。

```swift
@MainActor protocol StandbyEffects: AnyObject {
    func schedule(seconds: Int, fire: @escaping @MainActor () async -> Void) -> @MainActor () -> Void
    func outputting() -> Bool
    func retry() async
    func warn(reply: @escaping @MainActor (Bool?) -> Void)
    func reconnect(standby: Bool)
    func receipt(_ finished: Bool)
    func refresh()
    func releaseReceiver()
}
```

6. `Audio/VirtualReceiverManager.swift:94–138` 隐式 `init()` → 保留 live `convenience init()` 并加 `init(ports: any ReceiverPorts)`；原 registry/recovery 只在 live 创建，清理也不可触达真实监听，live registry 保留自身 deinit。原 `func matchesRoute(_ physical: OutputControls) -> Bool`、`func finishPhysicalCheck(_ physical: OutputControls) -> Bool`、`func activateDefaultOutput(virtualDevice: VirtualReceiverDevice, physicalOutput: OutputDeviceInfo) throws`、`func restoreRealOutputIfEngaged()` 均同签名。107–125、272–299、318–325 用 ports.defaultID、io.uid、io 构造双端 controls，activate/restore 代替恢复日志与默认设备动作；live 身份读取失败仍拒绝。`private func attachVolumeListeners(to virtualID: AudioDeviceID)`、`private func removeVolumeListeners()` 同签名，328–346 将 `makeNonisolatedVolumeBlock(owner:deviceID:generation:)` 的 HAL 地址翻译留在 live 适配器，manager 在 attach 时捕获当时 generation、ID 与 weak self，把调用现有 `handleVirtualChange(_:deviceID:generation:)` 的闭包交给 ports；live 跨队列投递需保持 MainActor 隔离。remove 仍由 manager 递增代号。替身不生成、不筛选代号，不替代 seed/changed。

```swift
@MainActor protocol ReceiverPorts: AnyObject {
    var io: any OutputControlIO { get }
    var defaultID: UInt32 { get }
    var monitoredDeviceID: UInt32 { get }
    func activate(physical: String, virtual: String) throws
    func restore()
    func attach(_ id: UInt32, deliver: @escaping @MainActor (OutputControl) -> Void)
    func removeAll()
}
```

**边界**：测试要求同一路由已有可信 seed 后的降音/静音不能丢，不授权把任意虚拟旧值当用户许可。系统原生直通、未纳入或排除的进程、用户改路由、设备断开、权限撤销、Tap 被系统移除、应用崩溃退出及外部硬件音量均非应用可持续拦截；Tap 存在也不是硬件持续静音保证。未评估真实故障频率、听感或产品放行。

FROZEN AS-039-DEV-014 r1 717149b7f4c4d73fcec53e1f54248f88bdb13787
