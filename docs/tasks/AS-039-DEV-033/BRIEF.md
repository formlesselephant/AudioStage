# AS-039-DEV-033 r1 · P01 首次静音 · G1-C

仅按 D 的 `docs/tasks/RC3_G1.md` 与直接委托，W inode 51370573。独写 W `Sources/AudioStage/Audio/OutputControls.swift` 和新增 `Tests/AudioStageTests/FirstMirrorMuteTests.swift`，FILTER=`FirstMirrorMuteTests`。只读参考 `6b78a167086407ab70c4e482215fd45f85cf2b38:Tests/AudioStageTests/FirstMirrorMuteTests.swift`，经核后可移植。不改管理器、控制器、监听和路由。

无初始播种时，固定音量但独立 mute 可用的物理端必须落实第一次有效静音；包括保护期与正常期、写被拒后重试，不能把未落实的值提前缓存。未播种的首个非静音不得解禁或抬高；错误设备、读错、标量与静音独立，已授权正常镜像不退化。保持现有上限、写前身份和写后回读，失败不可冒充成功；仅假 IO。换代覆盖和待机由后续接入，别扩大范围。须等主会话另发 G1-C 窗口再构建，准备阶段正常推进。
