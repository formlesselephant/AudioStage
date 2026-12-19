# AS-039-AUD-002 · r1 · 实时线程与 Swift 并发 · RC 2

## 一屏摘要

在单个 MainActor 写者、AU 同步完成 pull、HAL 持有注册块的前提下，审到的主链有实际读者退出证明：关门阻止新读者，奇数票据保留旧资源，退役不靠淡化或超时。未找到正常合同内可证的提前释放或 P0。**资源仍安全不代表切换成功。**

- AUD-002-F01 P1：淡化中反选原 BRIR，原选择可能被已取消任务的必需提交覆盖。
- AUD-002-F02 P1：AU 已分配但挂接超时后，管理器仍认为已加载，选同一项不能自愈，Wet 可持续静音。
- AUD-002-F03 P1：Match Dry Level 的三项值可来自不同块，结束与失效也未握手，结果会写回增益。另有 F04 条件性 pull 尾部问题。

建议 LEAD 优先安排离线屏障复核前三项，再决定新增请求代次、挂接确认和测量快照的成本。未要求用户真机操作；无紧急安全转达，不替主会话裁定发布。证据均为本轮静态 E2，外部行为假设 E0。产物在 `docs/tasks/AS-039-AUD-002/r1/`。

## 输入、覆盖与限制

目标 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，3.9.0/390.0.9，按任务书标识。指定根和 development/v3.9.0 核对通过，HEAD `0f0d7226e0e948654271d4431c6adfe8e4213fa8`，限定路径状态及目标至 HEAD 名称差异为空。以 `git show 0a0d070:<路径>` 取固定树，行号含空行。先列不变量、读生产入口记录假设，再看测试；暴露仅限用户指令、准入末行、本人任务材料、规定规范与源码内注释，未读历史、汇合页或其他审查。注释不是实测证据。

以下相对 `Sources/AudioStage/`，R=`Audio/RealtimeRenderEngine.swift`，G=`Audio/RenderLifetime.swift`，C=`Audio/AudioPipelineCoordinator.swift`，H=`Audio/PipelineHardware.swift`，E=`Audio/RenderEvents.swift`，A=`App/AppController.swift`，U=`AU/AUPluginManager.swift`。覆盖下表资源、控制端主要调用点及相关断言；DSP、UI、监听器仅沿接口抽查。未逐行覆盖所有算法、路由恢复、文件系统、第三方 AU 或 SDK 合同；未核本机安装、运行版本或真实 HAL。动态样本 0，频率未知；未编译、测试、执行被审脚本、审 IR、用消毒器、联网、读取私有数据或触碰设备。

## 关键资源生命周期矩阵 · E2

|资源|创建|发布|最后实际访问|退役证明|回收或失败保留|
|---|---|---|---|---|---|
|IOProc、布局、渲染器和工作面|C:47–52 关门，R:354–391 预分配|H.prepare:25–33，R.registerIOProc:826–843 强捕获 self 与会话，C:224–227 开门后 start|R.processIO:853–886、1466–1500；成功进入后 defer leave，拒绝仅清外部输出|G:13–37 关门且偶数，C:148–166 停、验空、注销后换代；迟到块仍要验 session|H:43–58 保留未注销句柄，R.deinit:394–415 才释放工作面。门空不是 HAL 已释放块，后者依赖系统合同|
|Music / Atmos 卷积、FDL 与 FIFO|A:711–733、857–865 独立新实例；`Audio/MIMOConvolverEngine.swift`:317–362 配置延迟与历史|R:654–683，G:70–95 先强持 candidate，再 release 地址|R:1023–1047 闲链重置也算读者；1686–1687、1888–1919 acquire 先 incoming 再 active，单读者内推进历史|G:39–46、76–95 发布后 RMW 划界，旧 current 转 retired 至票据变化；或 R:641–650 门空清候选|C:434–451 轮询耗尽仍保留；后续 collect 或停图，最后强引用释放才进 MIMO deinit:267–301|
|Surround 与内置 Discrete|C:476–484、511–544 创建或门空重配|R:688–694 Surround 用 slot；793–802 Discrete 强引用仅停用或独占时换|R:2067 起、1679 起；停湿后控制端亦会读当前对象重置|C:488–502、524–549 延迟任务取消可阻止摘除，淡出本身不授权释放；Discrete 依赖 drained|Surround 发布失败不清控制引用，旧票据未过不收；Discrete 由控制端和 R 双持有|
|AU 实例、块及其已分配资源|U:176–200、257–281 实例化、配格式与分配|C:316–331，R:778–790 成对持有 block 和 owner|R:1107–1159 同步 render 返回及校验；另有 MainActor reset|C:287–310、334–353 独占且门空才变更；A:2011–2035 停图后才允许 U:205–223 原地重配|A:1144–1151、1875–1882、319–333 摘除后才卸载，U:236–250 移观察者、显式 deallocate；仅 ARC 不足以防显式卸载|
|pull 输入双平面及输出 ABL|R:291–300、369–391|R:1107–1140 每次写 frames、重建输出头，2184–2194 闭包强捕获 PullStorage|同步 pull 内读 frames 与平面，返回借址时 AU 仍可在本次 render 内读；输出由宿主随后使用|门覆盖整个同步调用，不覆盖任意逃逸的后续调用；强捕获只保证存储未释放，不保证下一块不改写|PullStorage.deinit:298 释放输入，R:394–415 释放输出；异步越界使用无独立读者票据，见 F04|
|停湿历史与事件通道|C:47–52 安装 handler，E:11–25 创建 Channel|R:1318–1328 release pending 后 post；E:28–32 release OR 从空变非空才 signal|R:967–972 遇 pending 强制 Dry；R:138–145 MainActor 重置，`Audio/AUOutputSafety.swift`:5–12 检查分配|重置完成 release false，RT acquire 才重新进入；R:782–786 替换 owner 清旧义务；停图 C:163–165 先结算|E:39–64 等待线程及主队列强持 channel、弱持 events；析构置 stopping 并唤醒，最后 channel 析构销毁端口，不是同步 join|

## 交错、执行上下文与反证

1. **运行中替换**：HAL 读到偶数后用 acq_rel CAS 占奇数，同期第二次进入失败，不推进该读者票据。控制端先发布新 active、清 incoming，再对同一个 gate 做 acq_rel OR 0。若界点仍奇，旧读者即便已取旧地址且卡住也由 retired 保活；关门只改最高位，不改变去掉该位的票据。若界点偶，后续成功 CAS 经该 RMW 或后续 RMW 链获得发布，不能回读旧 active。跨两次加载可能见新候选与同一新 active，R:1903 排除同址双算。leave 为 release，collect 用 acquire；证明依赖单写者、不绕过门读取裸地址。epoch 回绕未作长时验证。
2. **取消及重入**：C.runSerialized:270–284 以尾任务串行并转发取消，await 允许同步 stop 抢占。C.transition:239–258 在拆前取消解除 fade；拆后同 revision 仍履行 finish，若同步重启改代则旧 continuation 不再接管。C:287–310 在等待独占超时或取消时跳过 body；C:341–348 同步 detach 仅由原开门者重开。已发出的 BRIR candidate 不能因取消就释放，故有 F01。A:708–745、848–878 的 detached 构建不随外层自动终止，取消守卫挡住未发布结果，不保证立刻释放算力。U:180–191 实例化返回后查取消，A:1914–1916 再查对象身份；不是所有 await 都有同样保护，例如 A:1923–1927 在清块等待后未重验取消就写错误与窗口状态，可能显示陈旧错误，未证明能释放在用 AU。
3. **停机失败与退出**：C:144–177 先改 revision、关门、置 inactive。pause 一般失败或读者未离开时直接报错，不改 session、不清候选、不摘 AU；坏设备特例仍验空。注销后若销毁 aggregate/tap 失败，`canConfigureWhileStopped` 可能为真，含义仅是无注册且门空，不代表路由清理成功；C:188 仍要求再停成功。A:319–333、2090–2109 与 `App/AudioStageApp.swift`:5–15、30–36 取消任务但不 join，失败不主动卸载，静态 delegate 仍持控制器；不推定进程退出时 OS 清理时序。同步 HAL stop 本身若不返回，后面的 drained 检查无法解卡。
4. **线程与实时成本**：`Package.swift` 使用 Swift 6 工具版本，未见默认 MainActor 设置。H 在 MainActor 调用非 Actor 类 R 的注册方法；IOProc、pull 在 R 非隔离上下文构造，RT 内未见直接等待信号量、Task、日志或显式堆申请。E:35–55 在独立线程 wait，主队列 acq_rel exchange 后按位处理；R:159–187 对布局与音量复查会话或票据。signal 是内核调用，不是零延迟保证；E:30–32 不查 signal 返回，41–44 非中断错误会终止中继，后续非空位可能不再唤醒，具体错误可达性未证。AU 同步调用可能阻塞，宿主无法靠 gate 限制插件时长。`takeUnretainedValue`、可选 block 复制、数组写时复制、ARC 释放落点与运行时隔离检查需另审优化 IR；不能从 `@unchecked Sendable` 或未见显式分配推出零开销。
5. **旁路回调**：`Audio/AudioSystemMonitor.swift`:25、534–542 与 `Audio/VirtualReceiverManager.swift`:338–349 用非隔离工厂，后者在回调内消费地址，仅传控制值到 MainActor；`Audio/SampleRateController.swift`:129–168 独立监听队列弱捕获并 release 写标志。U:292–339 失效通知主队列再建任务、参数观察者经非隔离工厂转 MainActor，不在宿主 IOProc 直接执行；nil 失效标识无法按实例过滤。`Audio/BRIRLibrary.swift`:205、1058–1070 转换器闭包修改局部 provided，位于非 Actor 构建链，依赖同次转换串行调用。第三方同步回调、嵌套 run loop 及观察队列实际调度未验证。

## 发现与最小复核

### AUD-002-F01 · P1 · BRIR 发布后反选丢失

- E2 事实：A.selectMusicBRIR:631–650 先持久化；swapBRIRSmooth:785–820 取消旧任务，按 C:122–134 的当前引擎判重。C.crossfade:418–442 在 begin 后只验 revision，取消令 sleep 抛错但被忽略，最终仍提交；C:435–440 才改当前引擎。
- 反例：近场运行 A，选择兼容 B，候选已发布而淡化正在 await，此时反选 A。A 仍是 current，反选提前返回，B 继续提交，无后继操作恢复 A。推断：偏好与实际渲染不同，直至下次切换或重建。置信高，窗口出现频率未知。若取消早于发布、B 已提交或发生换代则不成立；安全退役本身正确。
- 不属内存安全阻塞，建议阻塞该切换语义验收。离线在 begin 后挂屏障，反选再放行，比较最终 preset、偏好与弱引用。建议将判重放到队列内或记录最新目标后补偿，不能直接丢弃已发布对象；代价是可能多一次淡化。

### AUD-002-F02 · P1 · 已加载不等于已挂接

- E2 事实：A.loadPlugin:1901–1929 先 requireAU、摘旧；U.loadPlugin:191–200 已登记实例和选择。第二次 C.setAURenderBlockSmooth:316–325 若在 C:292–308 等 18×5 ms 淡出及 25×1 ms 排空尝试后仍有读者，返回 false。A:1914–1916 直接返回，不设错误或补挂。此处是轮询预算而非硬超时。
- 反例：第一次摘除成功，第二次挂接时无 AU 的回调被抢占并跨过排空窗口，之后恢复。R:980、1150–1156 按 required 保持 Wet 静音；A:1155–1160 同项直接返回，1869–1874 只在实例为空时重载。推断：持续静音而非 UAF。控制流置信高，实际调度概率未知。身份检查与拒绝未排空写入必须保留；重连 A:2022–2035 或重新选别项可恢复。
- 建议阻塞挂接失败恢复验收，非 P0。假 HAL 只在第二次挂接占门，待 false 后释放，断言实际 block、错误和同项重试；建议区分已分配与已挂接，在仍为当前请求时给可重试错误，避免无限重试或提前卸载。

### AUD-002-F03 · P1 · 自动增益读取非一致测量

- E2 事实：R:532–550 开始清零、结束 exchange(false) 后独立 relaxed 读取 Dry、Wet、Peak；processIO:869 已缓存测量开关，1393–1395 可以判失效，1481–1499、1545–1565 对有效块逐项写。A.matchDryLevel:432–459 定时结束并用峰值约束增益，A:404–409 写回偏好和设备配置。
- 反例：旧块三项已齐，下一块已写新 Dry、未写 Wet/Peak 时主线程结束，使用新 Dry 与旧 Wet/Peak。另一交错是结束先于在途块的失效通知。开关 RMW 不等待该读者，也不把三个值组成事务。推断：可能算错调整量，尤其突变块；不据此声称超出硬件安全界限。置信高，偏差大小未知。有限值检查、增益钳制、末级保护仍在，`UI/StatusBarController.swift`:517 禁止测量中再次点击，均不保证同块。
- 建议阻塞 Match 一致性验收，未见可证严重听觉危险。离线让合成两块比例可区分，在第一项发布后结束，只允许完整旧值、新值或拒绝；再测失效块。建议带测量代次的单写者完整快照或 RT 结束确认，主线程可放弃不一致结果，RT 不等待。代价为额外原子操作或一块确认延迟。

### AUD-002-F04 · P2 · AU pull 借址分支未补尾

- E2 事实：R.setupPullInputBlock:2184–2226 对非空目标补零，但双平面或单声道 nil 目标直接借出 source，字节数按 requested 而非 available；R:55、291–300、1107–1109 存储上限 8192，frames 只标当前块。E0 条件：插件在短块中请求更长输入并让宿主供址。例：前块 512、当块 128、请求 256，可能读到先前 128 帧尾部。并非已证越界、释放后使用或真实插件行为。
- 同帧请求无此差异；强捕获防提前释放，不能保证内容新鲜。代码分支置信高，实际插件可达性低至未知，非阻塞。离线假 AU 比较 nil 与预分配目的地的尾部，不加载真实插件。先核支持的请求合同，再考虑拒绝非等长请求或补零，代价为兼容性取舍或额外清零。

## 测试对照与交接

以下均在 `Tests/AudioStageTests/`，只读断言，次数为源码循环上限，不代表本轮跑过。

- `RenderLifetimeTests.swift`:76–116 假 AU 卡住、重入静音、拒绝停图再重试及迟到会话；132–177 排空超时、四步失败；179–229 旧悬挂任务、取消与 1000 次离线换代；242–303 奇数票据、弱引用、禁止第二退役。FakeHAL:15–40 不模拟系统 stop 阻塞或真实块销毁线程。118–130 查事件合并送达，不覆盖中继失效。
- `RouteTransactionTests.swift`:20–42 验拆后取消与同步接管；`BypassHistoryTests.swift`:168–203 验停机结算、同 AU 重挂及替换不误重置；`EnduranceTests.swift`:108–141 两链轮换 500 次，先完成再提交，不经 A 的反选判重，不能排除 F01。
- `FinalOutputTests.swift`:310–316 证明测试有 required 静音断言，不检管理器挂接恢复；245–247 只查顺序测量失效。`SafetyTests.swift`:323–350 同帧 pull 与移除，不覆盖借址短块。以上均未证明 F02–F04 不可达。

验收对应：矩阵覆盖创建至回收；交错 1–3 覆盖运行、取消、停机失败和延迟读者；4–5 区分隔离与实时成本证据。建议仅在另获授权后用合成离线夹具、独立 ASan/TSan、优化 IR 和硬件调度分别核验，不以单项通过替代其他证据。仅写本轮 STATUS.md 与 REPORT.md，未改源码、索引或提交 Git，无遗留进程和资源；交 LEAD 复核，可结束。

FROZEN AS-039-AUD-002 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
