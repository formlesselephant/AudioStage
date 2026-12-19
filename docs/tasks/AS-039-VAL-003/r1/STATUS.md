# AS-039-VAL-003 r1 · Submitted · 已冻结

[REPORT.md](REPORT.md) 已复读，SHA-256 `bba0aad7895c25004244e66e051fb2ed11437b3c6f58e78c58220f821f647e41`。

**窗口释放：B 已释放。** 两组按合同串行各编译、核符号和运行一次；前台已退出，无后台任务或等待者，6/6 屏障均收尾。限定源码差异为空，state 空，保留隔离根待负责人验收后另行确认。

E3：分拉重复、超当前块借址旧尾均两轮复现，拷贝补零。给定条件未复现提前析构、旧任务覆盖新代或连续故障失控。未证第三方请求合同、真实 HAL/AU、跨回调所有权、全部交错或 RT 性能；非产品验收。

首次授权止于 LOAD-1；原会话现获用户单项 LOAD-2、双槽及报告回传授权。新会话未参与实现或对应审查，已知任务书假设，登记时未见其他成果或现有测试；冻结后仅检索固定对象点名测试声明。开发根、分支、末行 RT 准入、交接父链及排他目录 0700 已核。未占计算窗口。

## LOAD-1 交接历史

已领取，先登记再技术核验。development/v3.9.0，C=`0a0d070de4869ef98b45fc73ee3a8dcd4b5392af` commit、Sources / Tests / plist 三对象及模板 3.8.0 / 1 符合共同规则；C→HEAD 限定路径 diff、限定 status 均空。工具仅查路径，未调 SDK。R=`/private/tmp/AS-039-VAL-003-r1-44316a7`，仅 lifetime、pull 两组，目录本人 0700，三源独立无链接，state/home/tmp/cache/out 空。未编译、未运行、无实测分母，尚不能确认 Swift 类型检查或行为。保留 R 至验收后另行确认。

**窗口历史：** 用户确认 B 空闲且无其他重载，获准使用 B。原状态、准入、基线、归属、三源摘要和空目录复核通过，按[执行合同](../../VAL_EXECUTION.md)串行执行。

## 切片和观测

逐文件 git show C:Sources/AudioStage/Audio/文件.swift，二次输出 cmp，shasum -a 256。UnderTest 依次拼接 RenderLifetime、PartitionSchedule、LookaheadPeakLimiter 全文，AUOutputSafety 1–8/14–71，TapInputLayout 1–50，RealtimeRenderEngine 1–823/846–1684/1861–1895/2026–2068/2088–2520，PipelineHardware 1–14，AudioPipelineCoordinator 1–24/27–52/114/117–120/138–233/270–369/505–513/524–528/546–551。各段标原行，补闭括号；不含 HAL 注册、设备解析和真 AU 扩展。未用的空间引擎、离散链和默认设备回落遇到即停；移除默认 HAL，显式假硬件、假单元、固定立体声类型、手动事件、虚拟等待，开放事件投递，增加门关闭与平面地址只读观测。无新增 unchecked、业务 IO、defaults 或测试发现入口。

lifetime：驱动强引用在安装辅助函数返回时即撤去；block 只捕获屏障，弱见证与计数独立，先暖机再在本代 block 内停驻；停图、25 次排空等待和拒绝解绑分新初态，计时记录 18×5 + 25×1，放行回执后等 reader 返回。slot 另作准入与收集对照，不冒充 AU owner 的存储。旧任务首次虚拟等待内同步重启，对照不重启。pull：错误和恢复各四块，按耳检查全帧；单拉、分拉和超当前块分别检查借址与拷贝。原件 2189–2210 忽略时间戳，借址不走拷贝补零分支，故需核重复和旧尾，仅静态假设。借址限同回调、原平面身份及已初始化容量，风险止读。两入口拒绝非本组固定参数。

## SHA-256

```text
original/AudioPipelineCoordinator b35887bfa6d7ce2db329c1f090764670974a5d0ce1e7e9ebb2d4eeaeb946dedc
original/AUOutputSafety d72e120ffc623f7881cd11052289cdad405a7839634409d739da99007c8260ee
original/LookaheadPeakLimiter befe2ca28648c98ed72db26d155705a7b7761c0e92427dc968219b8c9a631b0f
original/PartitionSchedule 5188101638ad3b48c90edd9ac419977664fdc5f815d9125a1d1df3a429cab8c0
original/PipelineHardware 90fa0e0ddc4084aae34e029fbba56e262f0c3c569542925d300adb4bf63093f0
original/RealtimeRenderEngine 35ccea0ad201c44d66227eca05f7ef0e57badecc8766fce67e6ad017aea85be1
original/RenderLifetime 02a9d7ef62bf214863b1da24d76c835d5ec774515ea5ee3176f5c73440f97a9a
original/TapInputLayout a9d9ea238712f98310acfdd6124a49d3b1cba3d49c7e380fa642679fca35de3d
both/UnderTest 1b1517e8c058941c2eac2f0cd6103d60b81e3e50390f678f0b10d406556e161a
both/Fakes d2e64ff504cf712c9af70433e72322a02b0fd187c4d797c31d77d8c6a73d80b6
lifetime/Probe bd073adf5dacd7b8f031d17b4b0a7506431cf46459d083dc4ce552bb8da7a6b9
pull/Probe aefa176e5e96907c61518ff8f70efd193aaef884d474fed5967227eb727cae87
```

## 读测试前冻结

96 kHz / 512，独立初态，对照至少一次，目标各两次。lifetime：独立对象析构一次作灵敏度对照；确认本代在读后撤去驱动持有，停图失败、超时、拒绝解绑期间弱引用应活且析构 0，放行排空、解绑成功并释放后应死且恰 1；正常退役同终态。旧 revision 捕获后重启，门关闭后旧提交应为 0，新左右特征全段误差 <1e-5；反序、漏放或串代均反证。屏障不到、额外强持有、对照失效不作通过。

pull：单位增益稳定 Wet，.625 输入，正常双路 .25；连续错误全段有限，首块峰值 ≤.25，零基帧 287 起精确零，恢复换特征不得回吐旧尾。双耳差异递增序列，等长单拉对照；两次 256 应按时间偏移连续或明确拒绝，512 后 128 请求 256 不应泄露旧尾；借址与拷贝分列拒绝、补零、重复与旧样本，区分合同外。只读已知容量，风险止于元数据。记首差、峰值、哨兵及分母。不证实际 HAL、第三方所有权、RT 性能或所有并发交错。
