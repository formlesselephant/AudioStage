# AS-039-DEV-021 r1 · P05 真实增益提交

Ready，A，遵循 [G0E](../RC3_G0E_RULES.md)。W `AS-039-DEV-021-r1`，C `dc884384c22a3229ed7aea252eb7f07aa6d8816b`。FILTER=`GainHostScheduleTests`。只改 `Sources/AudioStage/App/AppController.swift` 的增益提交相关局部接点和 W 已跟踪 `Tests/AudioStageTests/GainHostScheduleTests.swift`（原 SHA-256 `954a6f9e83276960e09822f8bd58ba45c33546c27ecc4469520d6808b836d076`）。该草案已有未绑定错误，不当作基线失败。

- 读 C 的 AppController、Persistence/PreferencesStore、Audio/{AudioPipelineCoordinator,RealtimeRenderEngine,RenderEvents,RenderLifetime}、AU/AUStateStore；预注册后可读草案并以 `git --no-optional-locks diff d712972e92f5f924293ccf4dd699e929d9fd6b46 f4a7bd5e2de14dd5ad925b70579a5e5bef1b0241 -- Sources/AudioStage/App/AppController.swift` 核已停写者的待机范围，不移植待机。Controller 当前唯一写者是本任务。
- 将草案 bind 接到线上也调用的原增益决策，允许最小局部提取，替换外部时钟、测量端、增益目标、UI 与档案保存依赖。保存须落真实 PreferencesStore 到内存 StoreValues；模拟换档与真实切设备分列。保留原 MainActor Task、弱持有、取消及同步写序，禁止构造完整 AppController、改待机/路由/渲染器、另造 gain 框架或在测试中重写决策。若超出最小接点可行范围则交阻塞与最小方案。
- 13 条原时间线各两份及断言负控。3499/3500 ms、A→B、手调同值换代、A 旧取消晚于新窗登记、延迟 Guard 与有效 Guard 配对；补 +4 遇 1.7→+2.5 一次且再消费无写。独算线性目标，按设备独立解码原始保存表、UI 副作用另列。明确假端只供输入，不能筛选旧通知。新旧无法识别时记录真实反例，不预先做修复。异常退出也必须释放 continuation、join；禁启动后台服务。记录给后续控制器写者的最小接口与冲突范围。
