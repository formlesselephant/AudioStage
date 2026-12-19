# AS-039-DEV-015 r1 · P05 Match 和 Guard 的宿主提交

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-1，SUITE=`GainCommitBoundaryTests`。**仅 Swift 测试草案和最小接缝差异建议，禁止编译运行。** 只读 C 下 Sources/AudioStage/App/AppController、Persistence/PreferencesStore、Audio/{AudioPipelineCoordinator,RealtimeRenderEngine,RenderEvents,RenderLifetime} 与 Tests/AudioStageTests/{RouteVolumeIntegrationTests,FinalOutputTests} 对应 Swift。

- 手动时钟及可控测量端，记录偏好、管线目标、合成档案和 UI 写。草案必须面向实际 Match/Guard/手调提交逻辑，不能复制正确算法自证；报告写出当前私有调用点、待批准 Swift 接缝、保持旧执行顺序及如何先用现有行为跑红测。不启动应用、真实 defaults、设备或插件，不擅改生产。
- 同设备正控、3499/3500 ms 切 A→B、手调、Guard 已回退、旧取消晚于新 begin、延迟 Guard 与手调两种顺序、变频及 bypass 分列。断言无旧写、同代恰一次、增益范围不变。用实际能让出的边界，不能人为插入同步段。另提统计三个字段发布的隔离验证入口、代际与拒绝规则，不把假端完整快照冒充真实 RT 一致性证明，禁止锁和新增 RT 追踪。明确如何释放等待者、区分未触发与正常拒绝。
