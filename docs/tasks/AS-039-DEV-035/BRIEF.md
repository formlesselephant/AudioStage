# AS-039-DEV-035 r1 · P02/P01 可信接收器与镜像 · G1-E

D 的 `docs/tasks/RC3_G1.md` 首批共同约定、运行与冻结方式全部适用。W inode 51390269。LOAD-1 先行，G1-E 需主会话另行开放后才可构建。仅写 W `Sources/AudioStage/Audio/VirtualReceiverManager.swift` 和 `Tests/AudioStageTests/ReceiverSafetyTests.swift`，FILTER=`ReceiverSafetyTests`。允许只读 Git 固定 `52a04fceac9a03a97fcd689c09006e9fb61286c7` 的同名管理器及 `Tests/AudioStageTests/MirrorGenerationTests.swift`。保持现有 RouteRecoveryStore、OutputControls 调用兼容，不写控制器、时钟、恢复账本或其他源。其余接入由主会话串行完成。

用户明确 Atmos「只接管标准 16ch」，只认可现有标准 UID 且输入输出均满足标准 16 声道，拒绝同名回退。禁止把已知不可信的同名虚拟端误作物理 DAC 回写。真实端遵循写前身份与必要能力、写后回读，任一未知不得冒充成功。覆盖选取与持有后 ID 替换、布局、镜像、默认接管入口，并给出控制器 stillCurrent 应调用的轻量校验接口以保护时钟。不能通过禁掉可信正控。保持既有设备授权边界，不做通用驱动识别。

修复首次核验完成时换代重播种吞掉尚未送达的静音或降幅。区分真实已播种值与初始化占位零，不提升、不解静音，不确定时不放行，旧代回调无效且正常新代仍可用。请先读准备/完成实际次序及旧测试，尽量小改，避免整套模拟 HAL。只用假 IO/内存，绝不创建真实监听、调用真实设备或用户目录。说明与 031 账本结果和 033 首次静音的接入边界，独立回归不可替代集成验证。
