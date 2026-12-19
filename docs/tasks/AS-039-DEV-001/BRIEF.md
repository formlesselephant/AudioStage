# AS-039-DEV-001 r1 · P01 首次虚拟静音

Ready，另需用户委托。[G0 合同](../RC3_G0.md)为必读。W 为 D 同级 `AudioStage-g0-001`，分支 `rc3/g0-001`。LOAD-1→获准 LOAD-2 A。W 唯一交付 `Tests/AudioStageTests/FirstMirrorMuteTests.swift`，SUITE=`FirstMirrorMuteTests`。只读 C 的 `Sources/AudioStage/Audio/OutputControls.swift`、`VirtualReceiverManager.swift`、`App/AppController.swift` 相关入口、`Package.swift` 和 `Tests/AudioStageTests/SafetyTests.swift`。不实例化真实管理器。

- 只用内存假 OutputControlIO，显式注入两个 OutputControls。P 无可用标量、有独立 mute=0，V 有标量和 mute=0，确认双方身份。以新 VolumeMirror 不调用 seed，V mute→1，原 changed 在 protecting=true 下连续投递两次。首投后立即要求 P 实读 1、有效写恰一次；重复不增写。另测 protecting=false。记录事件和请求，不把仅缓存当成功。
- 正对照先显式 seed 再投，区分 seed 对标量的返回和 mute 缓存；分别保护中不解静音、不抬高，错误 UID 不写，失败不冒充已落实。读失败与能力不存在分列。不得把用户降幅或首条安全静音反向覆盖。
- 不触碰待机、授权与监听时代生产实现。报告给出将该回归接到换代和待机情景尚需的最小注入点。仅测试红线，不修复。
