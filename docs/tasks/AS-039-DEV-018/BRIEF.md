# AS-039-DEV-018 r1 · P01 待机和保护票

Ready，须单项委托。[G0D 合同](../RC3_G0D_RULES.md) · W `AudioStage-g0d-dev-018` · B · SUITE=`StandbyTapLeaseTests`。只可改 W 的 `Sources/AudioStage/App/AppController.swift` 待机相关最小接点，以及确有需要时 `Audio/AudioPipelineCoordinator.swift` 初始化和淡出等待接点。另读 Persistence/PreferencesStore、Audio 下 PipelineHardware、ProcessTapManager、OutputControls、VirtualReceiverManager、RealtimeRenderEngine、RenderEvents、RenderLifetime、TapInputLayout、RouteTransactions。预注册后可看 Tests/AudioStageTests 下 RenderLifetimeTests、RouteVolumeIntegrationTests、SafetyTests 对应 Swift。禁改增益、虚拟管理器、渲染器和实际决策。

- 优先只提取原待机到期体供线上与测试共用，注入到期、活动、收尾副作用，保持真实非保留 transition、revision、gate 和 FakeHAL。不得初始化完整应用或默认 eager 服务。与 017 独立：此处不实现虚拟接收器，假释放请求只计数。允许在已有票和首检状态入口构造测试前置，并明确该边界未测 UI。禁止使用真实 defaults，复用 StoreValues 内存端。若需整体改造 AppController 或只能复制判定，停报。
- **线程边界**：协调器默认 installWetResetHandler 会启动 relay；本项无湿链，允许仅在显式假初始化跳过该注册，默认路径不变。不要启动任何后台监听。首块合成 processIO 须核状态、独立非零输入、输出 NaN 预填且全部写完，核有效授权后可出声的假 PCM 对照，禁放音。虚拟时间 29 秒恢复取消、30 秒到期，核未首检、未答、拒绝、关闭、正确授权、旧票/过期 revision、停图失败，分别记可达性。以原目标 Tap 存续、物理会话票、停图顺序、状态和完成回执判断，不能把未触发或图未运行当保护成功。若未答/拒绝/关闭在本边界同态，合并输入且不冒充三个 UI 样本。
- 禁添加保护修复。报告给 020 交接最小差异及并发边界。冻结后停止，不能自行转移 AppController 写权。