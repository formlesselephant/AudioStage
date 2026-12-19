# AS-039-DEV-005 r1 · P05 Match 测量失效

Ready，另需用户委托。[G0 合同](../RC3_G0.md)为必读。W 为 D 同级 `AudioStage-g0-005`，分支 `rc3/g0-005`。LOAD-1→获准 LOAD-2 C。唯一交付 `Tests/AudioStageTests/MatchInvalidationTests.swift`，SUITE=`MatchInvalidationTests`。只读 C 的 `Sources/AudioStage/Audio/{RealtimeRenderEngine,RenderEvents,RenderLifetime,TapInputLayout,AudioPipelineCoordinator,AUOutputSafety,LookaheadPeakLimiter}.swift`、`App/AppController.swift`、`Package.swift` 和 `Tests/AudioStageTests/{FinalOutputTests,RouteVolumeIntegrationTests}.swift`。

- 全内存、无设备。仅原引擎、合成 Stereo ABL、假增益 block，禁注册 IOProc、真实 AU、AppController、通知线程和默认管线。96k/512 暖机至有效 Wet，已知双耳非零输入与 .5 倍 Wet，调用 begin、真实 processIO、finish；同窗测量约 −6.02 dB 为正对照，独立算 RMS 和峰。没有有效块不得算测量成功。
- 新初态在有效块后、finish 前分别执行真实 armVolumeCheck 新票和在关闭并排空后 setSampleRate 换率，按生产顺序分开测；不给新有效信号，或仅有待首次确认块。旧测量不得作为当前有效结果，期望 finish 拒绝。显式取消应拒绝。另测新窗只计新特征，核有效样本、边界、票据。若当前入口不能表达该合同，报告应由哪个控制面负责，不改引擎或伪造回归。
- 这是测量失效回归，不等于宿主已写档。补充宿主 3499/3500 ms 跨档、第一字段后屏障、旧取消与 Guard 手调冲突的最小可测接缝建议；不通过私人反射、概率循环、sleep 或新增 RT hook 强行取证。
