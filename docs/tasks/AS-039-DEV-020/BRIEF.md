# AS-039-DEV-020 r1 · P05 增益宿主准备

Ready，须单项委托。[G0D 合同](../RC3_G0D_RULES.md) · W `AudioStage-g0d-dev-020` · **仅 LOAD-1，禁编译、禁改 Sources**。唯一新文件 `Tests/AudioStageTests/GainHostScheduleTests.swift`，SUITE=`GainHostScheduleTests`。只读 C 的 Sources/AudioStage 下 App/AppController、Persistence/PreferencesStore、Audio/{AudioPipelineCoordinator,RealtimeRenderEngine,RenderEvents,RenderLifetime}，预注册后可看 Tests/AudioStageTests/{RouteVolumeIntegrationTests,FinalOutputTests} 对应 Swift。

- 不是写第二套需求说明。交付一个可直接接入后续最小生产接点的 Swift 测试文件，及精确的待接线签名/调用点清单。优先原函数接收可控睡眠与记录写入，避免新增通用宿主框架，不能在测试复制正确决策。记录延迟时钟、旧取消、同代与换档、增益目标、偏好、档案和 matching 的有序观测。明确必须等待的真实让出点、不能插入的同步段以及原实现无法表达的合同。
- 先核 3499/3500 ms 截止前后、正常一次消费、空窗；给 A→B、手调后旧 Match 可能升高、Guard 已退后反升、取消 A 后 B 已开、同一数值不同代、Guard 迟到与手调后新 Guard 的成对反证。用独立数值预期，别用生产 clamp/linearGain 给自己算期望；安全无旧写与 UI 刷新次数分开。原 API 无事件归属时不要让替身代替业务判断。记录能否复用 StoreValues，不接入真实应用。
- 本轮只有草案，实跑 0。提交即停。018 交回后由 LEAD 审查共享差异，另行指定基线、写集、窗口与轮次；本轮不能自行接手或续跑。