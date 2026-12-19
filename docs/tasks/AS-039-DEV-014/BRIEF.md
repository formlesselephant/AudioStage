# AS-039-DEV-014 r1 · P01 待机期间保护与镜像换代

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-1，SUITE=`StandbyProtectionBoundaryTests`。**只交可落地的 Swift 测试草案与最小注入差异建议，禁止编译运行。** 只读 C 下 Sources/AudioStage/App/AppController、Persistence/PreferencesStore、Audio/{AudioPipelineCoordinator,ProcessTapManager,OutputControls,VirtualReceiverManager,PipelineHardware,RenderLifetime} 和 Tests/AudioStageTests/{RenderLifetimeTests,RouteVolumeIntegrationTests,SafetyTests} 对应 Swift。

- 草案须调用拟议真实生产接点，不复制判定。按原函数列明最小替换前后 Swift 签名、原调用点以及测试可编程的时间和副作用边界，写在 REPORT。优先复用 FakeHAL，禁止默认管理器、真实监听或真实 defaults。不得用独立理想状态机替代 AppController 逻辑。私有方法不可访问时，只用明确列出的待批准接口。不新增 RT hook 或时间等待。
- 假 29 秒恢复、30 秒跨界、已决定/未决定/拒绝/关闭、停图失败与过期回调，分别核保护票、假 Tap 是否仍承担静音、停机回执及授权后正常待机。不能以不进入待机分支冒充对照。再覆盖同路由虚拟 .60→.05 和 mute 0→1，投递早晚与旧代通知，核物理与虚拟两侧有序写、不可抬高或自动解静音。给出首次失败断言及退出汇合方式。列出应用无法拦截的系统直通，不能保证硬件持续静音。
