# AS-039-DEV-017 r1 · P01 可信镜像换代

Ready，须单项委托。[G0D 合同](../RC3_G0D_RULES.md) · W `AudioStage-g0d-dev-017` · A · SUITE=`MirrorGenerationTests`。唯一可改源码 `Sources/AudioStage/Audio/VirtualReceiverManager.swift`，仅测试依赖注入。另读同目录 OutputControls、RouteRecoveryStore、CoreAudioHelpers、App/AppController 的首信号与镜像调用，预注册后可看 Tests/AudioStageTests/SafetyTests 对应 Swift 文本。禁改 AppController、镜像算法或账本。

- 在真实 manager 的激活、重播种、监听换代、回调与解除路径，只替换设备属性、默认选择及读取、恢复存储和监听外部 IO，保留真实身份判断、listenerGeneration 变更和 mirror.seed/changed。显式假端初始化及析构不能创建系统 registry、默认恢复目录或调用 HAL；测试不需要接入真实设备发现。保留默认线上初始化和回调隔离，不以假端自行决定通知过期。若必须重构完整管理器先停。
- 两端同 UID/ID 持续、已可信 seed 后，分别 V .60→.05、mute 0→1，通知早于或晚于第二次 finishPhysicalCheck，各两份新初态。记录物理、虚拟实值，写入方向/次数及成功回执。对照无变更、早通知、过期回调再送独特下降值与新回调同值；证明新回调可正常送达，避免缓存伪通过。旧代不得有写，重播种不得覆盖已发生的用户降幅或静音。禁止用任意首次陈旧虚拟值代表用户授权。
- 只复现，不修复。报告指出对 018 的最小只读边界，不要求对方等待或调用本 W。禁真实监听、跨线程测试回调和后台遗留。