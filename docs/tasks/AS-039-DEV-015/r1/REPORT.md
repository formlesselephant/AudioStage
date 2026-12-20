# AS-039-DEV-015 r1 · P05 宿主增益提交

LOAD-1，E2 静态推导，非红测。未编译、未执行，运行命令、退出码、日志、实测断言值均无，执行样本 0。只交草案，C 尚无下述两个类型，不能直接纳入构建。

D development/v3.9.0 HEAD `58864582b70764a8e8d0a6b9343a6db02f8a04e5`，基线 `4cb1a1b22c89e5ed9cce7bf2754654192d2edae8` 到 HEAD 及限定索引、工作区无差异。W rc3/g0b-015 共库、初始干净、HEAD=C，唯一父为基线，唯一新增 Tests/AudioStageTests/IsolatedFixture.swift；Sources、Tests、Resources/Info.plist 对象依次 `2e0a42f0eb281ba95921d8713c0eedb630608661`、`d67c2ce2c6d669a0b2dd091592f2363babe94dea`、`d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`，模板 3.8.0/1。核验用 git --no-optional-locks 的 rev-parse、show、diff --name-status、status -sb -uall，点名原件按干净 W 读。末检 W 跟踪差异空，仅未跟踪 `Tests/AudioStageTests/GainCommitBoundaryTests.swift`，全文复读，shasum -a 256：`10577f544f3ee2ae6574f09b369e4cc7c647ed6df3ec1b23847c45e9805a5860`。

## C 的真实入口与反例

以下路径相对 Sources/AudioStage。App/AppController.swift:205–210 菜单进私有 selectOutputGainDB、matchDryLevel。404–410 按钳位→偏好→管线线性目标→当前档案→刷新同步执行；559–600 按活动 UID 或回查设备且启用才存，切换可载入另一档案；1514–1612 默认设备变化、1654–1669 变频可重连，不等于 2090–2107 全取消。Audio/AudioPipelineCoordinator.swift:38–39,145 有 routeRevision，79–88 转发测量等操作。AppController:432–461 仅开始检查状态，取消旧任务后立即 begin，新任务睡眠返回后按当时偏好计算；旧 catch 无归属检查就取消共享测量、清 matching。不能在 finish 与写入间插队。

Audio/RealtimeRenderEngine.swift:1395–1410 发布 pending；RenderEvents.swift:28–53 合并通知，AppController:129–133 再排 MainActor，418–430 先消费再判断当前状态和增益。引擎 433–445 是单值交换，bypass 开启会清 pending 和测量；740 也清 pending，不能假定跨重连仍有旧 Guard。测量 532–554 的单标志并不绑定设备。Persistence/PreferencesStore.swift:162,524–561 规定 ±12 dB、0.1 dB 舍入。Tests/AudioStageTests 下 RouteVolumeIntegrationTests:23–83 关注路由授权；FinalOutputTests:223–248 覆盖渲染回退和中断测量，不替代宿主四端验证。

## 最小接缝建议，待批准，不含修复

在 AppController 同文件提取内部 `@MainActor final class GainCommitHost`，`init(port: any GainCommitPort)`，只读暴露 isMatchingDryLevel；原三个私有入口同名委托，原控制器持有唯一实例，端口适配器弱回指控制器。迁移任务取消句柄、matching、三段原逻辑和全取消中的 Match 部分，刷新读取同一状态。`@MainActor protocol GainCommitPort: AnyObject` 的精确属性及方法按草案 11–69：除 outputGainDB 可写外输入只读；uid、routeRevision、sampleRate 是上下文观察值，首轮不增加读取或校验。真实端直接接现有偏好、管线、persistCurrentDeviceProfile 与 refreshUI；假端只记调用和注入数据，不计算增益决策。UI 记录刷新请求，不证明菜单已绘制。

唯一时间替换 `func schedule(milliseconds: Int, resume: @escaping @MainActor (Bool) -> Void) -> @MainActor () -> Void`。真实适配仍在 begin、刷新后创建原 MainActor Task，原 sleep 抛错同步调用 resume(true)，正常返回仍先检查弱引用和 !Task.isCancelled 再 resume(false)，返回取消闭包只 cancel 原任务；回调弱捕获宿主，不加 Task 跳转。不把 catch 改成安全拒绝。保留 Guard 原投递和 consume 顺序、旧偏好读取次数及 nil 刷新。禁止在同步提交中埋等待点。测试只模拟睡眠已经登记的路径，3499/3500 相对登记时刻，3500 是到期但恢复前先处理 B，不代表截止后一定切成功。

另获授权后先仅接线、复核行为等价，再隔离过滤 GainCommitBoundaryTests；先过同代控制，再核对下表失败位置，保存原日志与分母。编译失败、未发现、未进入、控制失败均无效。之后才另审修复。尤其旧 pending 和手调后新 pending 在 C 的消费接口完全同形，不能靠拒绝所有手调后 Guard 过关；后续需让发布归属可辨，例如随合成 pending 注入发布时增益代，与真实端同契约，不能由测试替宿主判断过期。

## 草案判据，均为预期

5 个测试方法，11 个参数展开场景，各先一份独立 control:99–115，再两份独立目标，共计划 11 控制、22 目标。初始 A=6，B=9，合法运行、Guard 开、无故障。控制 3499 未提交，3500 Δ=2、峰 −10 得 4，随后 excess 1.75 得 2.5；每次精确比较偏好、线性目标、档案 UID/dB、UI 顺序与次数。线性换算复用现有纯函数，不独立验证 powf。

- staleMatchCannotCommit:119–156，A→B 两时点各一行参数，手调 8、Guard 已退到 4.5、96→48 kHz、bypass 各一行。目标只容一次结束刷新，偏好、管线、档案不动。若测量仍有效，旧代码分别可能写 B=7、7，A=6、2.5、4；bypass 清测量应为反证。设备/变频仅注入完成后的宿主上下文，非 HAL 重连实证。
- lateCancellationCannotOwnReplacement:160–177，100 ms 新 begin 后才交付旧 catch，不得 cancel、清新状态或写；3600 新代恰写 4。旧代码可能先取消新测量，导致新代无写。
- queuedGuardRespectsManualGain:182–195，先发布 1.75；手调先到只准写 8，旧代码可能再削至 6.5；回调先到准写 4.5 再写 8。freshGuardAfterManualGainCommitsOnce:199–210 手调后才发布，消费 1.75、0，只削一次至 6.5。
- gainBoundsAndPeakCapStayIntact:214–228，Δ=−5、峰 −1 得 3.5，手调 ±99 落 ±12。不是所有舍入、异常输入或 RT 限幅验证。

start:91–97 要求 begin、活动、期限与 UI。deliver:71–79 移除唯一等待并同步恢复；取消只标记，晚交付可复现。正常检查投递、结束或消费及四端，未触发不能算拒绝；提前失败 defer release 丢弃剩余闭包，无真实 Task、continuation、睡眠或轮询。草案选择保持 matching 至到期再刷新，若另选立即取消 UI 语义须先裁决。

## 三字段隔离验证另案

RealtimeRenderEngine:869 先读 active；1545–1564 消费 reset 并依次 relaxed 写 dry RMS、wet RMS、raw wet peak；532–554 begin 清零和 finish 交换标志后分读不构成三字段事务。RenderLifetime:4–46 的回调准入 epoch 不是测量代。假端完整结果不能证明快照一致。

建议另批把同一组三原子和生产读写顺序抽成内部值容器，离线测试独占实例直接分步调用相同字段写原语与真实 finish 读端，不在 RT 加锁、打点、回调或等待。用可区分的有效三元组 A/B，分别在写入 0/1/2/3 字段边界取新实例，另做旧回调已读 active 后 cancel→新 begin→旧发布。核实际字段写进度、代号和返回值；完整同代稳定发布只消费一次，重复 finish、无有效样本、跨代、写中或读前后发布序不同拒绝，未进入写端单列无效。先在 C 等价路径暴露混合读，再单独审测量代与稳定发布序协议，绑定回调所取代而非晚写时补读新代；不能把离线排程当内存序证明。

无计算窗口、构建根、后台进程或待释放等待者。未改生产、索引或提交。回退为负责人不集成 W 草案；原件保留，修订另授权。

FROZEN AS-039-DEV-015 r1 717149b7f4c4d73fcec53e1f54248f88bdb13787
