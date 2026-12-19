# 任务报告 · AS-039-AUD-006 / r1 / RC 2

## 一屏摘要

- **请 LEAD 立即阻止候选 BRIR 脚本直接运行。** AUD-006-F01：同名 Personal 普通 WAV 可被删除，且验证返回失败仍会换链。现有 staging 测试针对另一脚本，无法拦截。已在会话告警，未接触个人资产，不能推断已发生损失。
- **首信号静音与故障静音不能只凭稳态通过。** F02：票据在渲染中途重新设防、AU 连续失败的中间块均有漏检窗口。F03：挂起回调的测试自身持有替身，无法单独证明宿主保活。
- **状态文件正确不等于声音正确。** F04：缺设备与插件切换至最终 PCM 的独立验证。另有调度、时间轴期望同源及交叉淡化取样缺口。路由回读失败和一般退役已有较强局部断言。
- E2 固定树静态审查，不是实测。建议先隔离危险入口，再由 LEAD 另委托三组离线 VAL；成本是临时文件沙箱、可控回调屏障及状态替身，不需真实设备。除限制脚本执行外不代判应用或发布。产物仅本目录 REPORT.md、STATUS.md。

## 证据与限制

`development/v3.9.0`，HEAD `f3147cf440254eae2d14eb2668794061e3f6cf9c`，受限路径工作树干净且相对固定对象 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af` 无差异。安装包 plist 为 3.9.0/390.0.9；固定树 Resources/Info.plist:21–24 为 3.8.0/1，Scripts/build-app.sh:44 直接复制。仅说明不能从模板推定成包身份，未追溯打包过程或核验运行二进制。

先按手册和生产入口写下六项假设，再枚举 Tests/AudioStageTests 全部 20 个 Swift 文件、检索符号、抽读关键断言与夹具，并核 Scripts/tests 两脚本。复核用 `git show 0a0d070:<路径> | nl -ba`；下文 A、U、T 分别指 Sources/AudioStage/Audio、Sources/AudioStage/AU、Tests/AudioStageTests，Swift 名省略 .swift。E1 为当前手册及 SOP，事实和断言来源均为本轮 E2；假设变异仅为反例推演，不是注入结果。“必败”限给定夹具走到对应断言且所述输出出现。实验次数 0，无通过率、历史转引或硬件结果。

### 不变量与断言位置矩阵

|接口与生产预期|固定树测试及已有反证|应检错误 → 是否必败|
|---|---|---|
|听觉：A/OutputControls.protect:93–105 逐路只降；A/RealtimeRenderEngine.processIO:946–965、1466–1472 两次防线，未经许可输出全零|T/SafetyTests.quantizationNeedsRealAttenuation、connectionCeiling、simulatedHardwareSteps:158–196；T/InputLayoutTests.firstSignalCannotPassOnTimeoutOrStaleConsent:93–109；T/RouteVolumeIntegrationTests:83–104 换票与真实渲染|假 DAC 接受 0.69 会在 169 失败；只删写出前复检则不必败，见 F02。不能推断真实 DAC 或声压。|
|释放：A/RenderLifetime.RenderSlot.publish/collect:76–95；A/AudioPipelineCoordinator.stopForConfiguration:148–166，末读者退出才回收|T/RenderLifetimeTests.retirementCannotBeFakedByTimeoutOrAnUnrelatedCallback:259–280 主动清强引用；T/EnduranceTests:55–83 解绑后检查弱引用|普通 slot 在读者离开前丢弃唯一引用，275 必败，收集后仍持有则 279 必败；AU 独立 owner 提早释放不必败，F03。|
|路由：A/RouteRecoveryStore.activate/restore:53–90 只恢复原 UID，写后确认才清记录；Coordinator.stopForConfiguration:144–177 失败不可建新图|T/RouteRecoveryTests.restartRestoresOnlyOriginalDevice:27–41、ownershipNeverInferredFromBlackHoleAlone:43–57；T/RenderLifetimeTests:160–176 四个拆卸故障；T/RouteTransactionTests:20–41 取消和重入|写被忽略却返回恢复成功，37 必败；误清记录后空成功仍有 40 的 UID 校验。此模拟分支证据充分；不证明系统退出时一定调用、HAL 异步生效或真实句柄释放。|
|DSP：A/PartitionSchedule.init:8–17、A/MIMOConvolverEngine.renderAtmos714:544、A/LookaheadPeakLimiter.configure:82–87，图内延迟固定，连续样本不重不漏|T/OfflineImpulse:5–15 双耳单位脉冲；T/FinalOutputTests.tapToOutputImpulseBudget:77–118 独立列 137 帧房间、73 帧 AU 和前瞻；T/PartitionTimelineTests:26–59|96 kHz 已测湿路脉冲晚一帧，117–118 必败；非表列计划共同偏一帧不必败，F06。|
|插件：U/AUPluginManager.setActiveDeviceUID/applyPendingDeviceStateIfNeeded:145–164、restoreState:283–290，恢复要作用于当前块|T/SafetyTests.offlineRenderInstallsAndRemovesAU:323–350 有实际半增益；T/BypassHistoryTests.offlineAppleDelayClearsTailWithoutLosingParameters:115–149 有离线系统 AU 参数和尾音对照|将 B 恢复成 A 的同插件状态不必败，F04；直接丢掉半增益块则 348 必败。|
|文件：Scripts/build-production-brirs.py:252–293 新 staging；个人原件不得被任何生成入口替换|Scripts/tests/brir-staging.py:11–48；T/SafetyTests.personalImportNeverReplacesAnExistingFile:9–39 验字节与链接|Swift 导入覆盖哨兵会在 33–34 失败；候选脚本删同名文件不必败，F01。|

### 薄弱证据优先级与反例

**AUD-006-F01 · P0 数据保护，E2 高置信，阻塞该脚本执行，转 LEAD。** Scripts/build-candidate-brirs.py:17–20、53–64、354、434–463：直接启动 main 且输入可用时，先写固定 Experiments 名，再 verify；返回 False 不跳出循环，Personal 下如 `Studio - Salford.wav` 是普通文件也满足 exists，454 unlink 后才建链，457 才汇总失败。无同名、上游抛错或无写权限可阻止该次删除；并非应用自动执行的证据。Scripts/tests/brir-staging.py:11–16 只抽生产 builder 的 main，23–28 从被测 AST 生成同源九个名字，33–48 在首次读入即中断，能查目录拒绝和当时字节，不能查清单身份、写出后失败或候选脚本。推断：即使全绿也可能丢原件，非单纯未覆盖。最小复核 V1，禁止用原脚本真实路径复现。

**AUD-006-F02 · P1 听觉防线验证，E2 高置信，不单独阻塞，生产有复检。** Sources/AudioStage/App/AppController.swift:501、517、538 与 A/RealtimeRenderEngine.processIO:946–965、1142–1147、1466–1472：若非零输入通过首检，在 AU 返回前重新 arm，只移除末检会使当前块可能漏出。T/RouteVolumeIntegrationTests:88–101、T/InputLayoutTests:98–109 均在调用之间设票；T/FinalOutputTests.invalidFirstSignalIsNotAnAuthorizationRequest:318–326 首次异常只断授权，不能证明该块静音。另 T/FinalOutputTests.Rig.run:31–39 复用输出，selectionDoesNotFallBackToRawInputWhenDetached:310–315 只看第 20 块；unitCannotLeakStaleOrUnattenuatedPCM:337–347 首故障块只限幅至 0.25，容许整块重复旧值，接着 run(3) 只查第 4 块。第 2 块单次直通可能漏检。反证：finalAtmosCeiling:42–53 在预热后逐块全扫，A/AUOutputSafety.finish:46–69 有失效斜坡，不能要求首个故障样本立即为零。V2 区分两种静音。

**AUD-006-F03 · P1 资源所有权，E2 高置信，不单独阻塞，有强所有者实现。** A/RealtimeRenderEngine:284、setAURenderBlock:778–786 保存 owner；T/RenderLifetimeTests.stalledFakeAUKeepsItsBlockAndBuffersAliveUntilCallbackExit:58–115 的 unit 被 defer 和闭包强持有，82 未传独立 owner。阻塞→停机失败→拒绝解绑→放行确实检查重入、完成和 detached，但即使宿主改为弱持有独立 owner，也不必触发这些断言。T/EnduranceTests:59–78 同一 marker 又被状态监听持有，能查最终泄漏，不能定位提前丢失；Scripts/tests/surround-faults.py:8–14、31–43 通过文本替换及重复清理计数核 24 条构造路径，不验证真实 AU 在途寿命。影响是早退役回归可能漏报，非已证悬空访问。V2 用不捕获 owner 的块。

**AUD-006-F04 · P1 插件状态，E2 高置信，不单独阻塞，未证串用。** U/AUPluginManager:145–164、226–233、283–290 取消延迟保存、按 UID 恢复；U/AUStateStore.loadState:73–92、deviceStateFileURL:141–149 有路径分离和旧状态迁移。若 A 保存→切 B→应用待恢复时错误忽略 UID，可能带入旧校准。固定树 Tests、Scripts/tests 检索 AUStateStore、AUPluginManager、fullState、saveState、loadState 无命中；矩阵中的真参数复位与直装替身不走持久化。T/SafetyTests:334–348 又只看第 30 块末右样本，不能证明双声道或第一有效块。V3 查保存、重建、PCM 三层。

**AUD-006-F05 · P2 路由切换时序，E2 中高置信，不阻塞。** T/RenderLifetimeTests.staleSuspensionCannotClearNewSessionsBlock:179–192 启任务后固定睡 12 ms，再停机装新块重启；A/AudioPipelineCoordinator.withRenderSuspendedSmooth:287–310 需先捕获 revision 并等待淡出，316–325 才提交。无已进入旧 revision 的握手，调度晚或睡眠超期可能错过目标窗口，造成误败；即使 190–191 成立，也只知未提交且有块，错误替换为另一非空块不必败。反证：T/RouteTransactionTests:33–41 在 prepare 内强制重入，能可靠测该入口。V2 以事件同步并验新块特征。

**AUD-006-F06 · P2 DSP 独立性，E2 高置信，不阻塞。** T/PartitionTimelineTests.declaredLatencySurvivesUnexpectedSizesAndReset:47–58 以同一个生产 d 配置和移位期望；若仅 176400 Hz/300 帧计划算成 507 而非 508，波形忠实执行错误延迟仍可过。T/OfflineDSPStudy.fifoAndFixedDelayReference:17–65 自建队列但复算 gcd，实际首批零数仅打印。反证：矩阵中的硬编码表、跨链脉冲及 T/FinalOutputTests:155–188 正弦和相同 Atmos 引擎全块误差限制有效；不能泛称全套同源。T/EnduranceTests.alternatingRoomsRetireAfterRealCallbacks:120–138 只看左尾 y[1022]，两房间延迟相差一帧而输入恒定，右声道中段错位不必败。V2 增一组非恒定输入。

## 最小后续 VAL 与交接

以下仅建议，须另授权，均为离线合成，判据为建议门槛，不加载用户插件或触发输出。

1. **V1 文件保护先行。** 先静态拒绝固定个人根及非排他写入；仅在另行隔离、真实目录不可达且入口已可注入临时根后，用独立清单、普通同名、悬空链和指向哨兵的链接，覆盖验证 False 与首个输出后失败。冲突必须拒绝；原件目录项类型、链接目标和字节变化数均 0，授权 staging 外写入 0。未隔离不运行。
2. **V2 共用假 HAL、屏障 AU 和双声道逐块记录器，分场景重置。** 96 kHz/512 稳定非零后，在首检后、末检前设票再放行，当前及待授权块全部有限且精确零，旧票成功 0，正确放行后有信号。另用 0.625 输入、故障前 0.25 恒值，持续报错，首块不超过 0.25，96 帧下坡加 191 帧前瞻后全零，逐帧含中间块。独立弱探针移除外部引用，读者退出前析构 0，排空解绑后恰 1；旧 revision 已捕获再重启，旧提交 0，新块左右增益特征误差 <1e-5。单独以 176400/300、512 分区枚举 128 个累计余数，最大 508；单位 IR 无额外延迟时比较卷积输出与双路非周期输入，错位 0 帧、全有限、最大误差 <2e-6；同延迟相同引擎交叉淡化也查全块。超时记未到屏障，不能算通过。
3. **V3 临时 defaults 和目录，两个 UID、两个插件 ID。** 用具有实际状态到增益映射的离线替身接入管理器，预置 A/P=0.5、B/P=0.25、A/Q=1，切换并重建后回 A/P，另测迟到保存。独立读回键值，错写 0；0.25 双声道输入在已知延迟及淡入结束后分别为 0.125、0.0625、0.25，最大误差 <1e-5；第一有效块不得出现旧状态特征。替身不代表第三方 AU。

按职责交叉核对 001–005 与 008 相关的音量/最终输出、读者/句柄、路由、卷积、AU、文件及脚本验证接口，不推断其他任务结论。仅见指定规则、SOP、路线图末行、本人任务及固定树；未读其他任务、历史或汇合材料。非逐行全仓审计，未验证真实硬件、系统调度概率、第三方 AU、UI 体验、性能、发布包及全部工具。未执行测试、构建、被审脚本或危险复现；无源码、索引及设备改动，无后台资源。请 LEAD 复核 F01，另行决定 VAL；本轮冻结后可结束。

FROZEN AS-039-AUD-006 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
