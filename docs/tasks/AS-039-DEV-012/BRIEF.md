# AS-039-DEV-012 r1 · P05 从真实 limiter 到待消费 Guard

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-2 C，SUITE=`GuardIntentBoundaryTests`。只读 C 下 Sources/AudioStage/Audio 的 RealtimeRenderEngine、LookaheadPeakLimiter、TapInputLayout、RenderEvents、RenderLifetime、AudioPipelineCoordinator，App/AppController 增益相关段与 Tests/AudioStageTests 的 FinalOutputTests、RouteVolumeIntegrationTests 对应 Swift。禁止实例化 AppController、默认管线、注册监听/IOProc、真实 AU、偏好与实际设备。

- 使用原引擎、96k/512 Stereo、确定合成输入、真实 processIO 与 limiter，获得真实正增益下超阈的待消费 trim。避免预先消费；用配对新实例证明同序列确实产生正事件，先核正控只消费一次、无超限/Guard 关闭/零增益不误扣、完整 reset 与稳定旁路清理。注明块序、峰、GR、trim、过载和冷却起点。不得直接写私有原子。
- 同一输入停止送块后，在消费前分别改变有效目标增益、重设音量票、关闭再开 Guard，再取 pending，另测消费先于变更。每种至少两个新初态，核旧事件能否被区分或拒绝。原始 pending 非零只说明引擎交付未作废，不能代替手调后宿主实际误写；若应由宿主负责，清楚注明当前 API 的限制及红测所属层级。不能强行要求合法同代事件丢失。对照失效不归为生产红线，不做概率竞态或真实听测。
