# AS-039-DEV-027 r1 · P07 双链发布和退役回执

2026-12-20 · 第七项 Ready。首条委托仅 LOAD-1 准备，不编译、不自动取槽。用户允许资源足够时提高会话并发，不等于增加编译槽。此为独立补充合同，不改首发六项。

## 权限与身份

- 从 D `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev` 启动，读 D 的 AGENTS、本页和 [G0E 规则](../RC3_G0E_RULES.md)。本任务采用该规则的身份核验、排他先登记、文件边界、预注册、阻塞、唯一构建命令和冻结要求，但**只对本人**以本页替代其首发 ID、D 派工快照、C 表和窗口分配。D 快照 F=`56fcd575e103cd5c53a2516b9541ee4bb47ae4af`，只查规定代码范围。按规则只核路线图末条须 G0E Open 且点名本人。仅 D 本人 `r1/STATUS.md` 和 `r1/REPORT.md` 可写。不得读他人状态、报告、委托页、其他工作树或自行集成。
- W `~/Developer/experiments/.worktrees/AudioStage/active/g0e/AS-039-DEV-027-r1`，分支 `rc3/g0e-dev-027-r1`，固定 C=`717149b7f4c4d73fcec53e1f54248f88bdb13787`，Sources `2e0a42f0eb281ba95921d8713c0eedb630608661`，Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`。只新建 W `Tests/AudioStageTests/RoomSlotHandoffTests.swift`，FILTER=`RoomSlotHandoffTests`。禁改任何既有文件、Sources 和既有测试。

## 技术交付

1. 读 C 的 Sources/AudioStage 下 Audio/{RenderLifetime,RealtimeRenderEngine,RenderEvents,AudioPipelineCoordinator,MIMOConvolverEngine,PartitionSchedule,BRIRLibrary,TapInputLayout}、App/AppController 的房间选择与批量替换段，均为 Swift。记录独立预期、触发屏障和反证后，才可读 Tests/AudioStageTests/{EnduranceTests,BypassHistoryTests,RenderLifetimeTests,OfflineImpulse} 对应 Swift。不得实例化完整应用、默认协调器或实际 relay，不调用真实音频、偏好、文件加载、系统监听或后台工作。仅内存合成 IR、原 RenderSlot、实际渲染器和离线输入。
2. 不重复千轮耐久。用两份新初态分别锁定音乐、Atmos 的实际发布前、候选已发布但尚未结束、淡化完成、提交、退役和显式关门排空。至少一组无回调完成回执；以 gate 真实租约/阶段回执、不同脉冲指纹、弱引用和收尾观察区分两链。原 reader 未退出不得回收，退出后确认可释放，测试自身不能额外强持有旧 owner。不要凭固定等待、虚假 done 或 UI 判断。已发布后必须提交或安全停图，不能直接丢弃旧 owner 造事故。
3. 让其中一条链独立切换，核另一条未被误清或串历史。刻画 A→B→A 所需回执，明确哪些行为必须在 AppController 后续测试验证；手动提交不得冒充宿主已采纳最后意图。无可达挂点时交最小缺口及已有实证，不改协调器、不在测试重写理想选择器、不强行造红。实际状态、对照、未覆盖路径分列。日志限标量，禁整块 PCM 展开。

## 分段放行

- 首次仅登记、静态核验和新测试文件草案。写清摘要、原始写集、隔离条件，状态 Running 待窗，回对话；不建 .build、不冻结、不轮询、不占计算窗口。若有技术阻塞照合同停报，不得作为普通待窗继续。
- 仅当 LEAD 复核已有 DEV 的释放、指定可复用的单槽，且用户在原会话明确确认槽号、无冲突及批准后，复核本轮 STATUS、分支、HEAD、本人新测试摘要、写集及无构建残留，才准按当批唯一命令一次前台 Release -j 1，禁止重跑其他任务。首轮移交前的“未占用”、静态任务结束或工具空闲均不是释放。最终 `FROZEN AS-039-DEV-027 r1 717149b7f4c4d73fcec53e1f54248f88bdb13787`，依规则回传、释放即停。
