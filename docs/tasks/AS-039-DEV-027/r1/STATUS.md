# AS-039-DEV-027 r1

Submitted · LOAD-2 A 已释放，本人唯一前台退出码 0，无后台任务，冻结停写。REPORT.md SHA-256 `465227760b88c547a729288d5c8443959d59bab7ece430bb2b36906d210c8d2c`。E3 点名 1 suite、2 方法、4/4 参数用例通过，12 张独立图；未验证宿主最后意图。W 保留测试及 .build/g0e 隔离证据。

## 领取与续窗记录

原会话用户确认 LEAD 核实释放并分配 A、无其他重载、批准单次前台。复核 W 分支、HEAD、树、摘要、写集和无构建残留，Swift、SDK、Testing 插件、无外部依赖清单与唯一过滤目标符合合同。

原始写集：D 仅新建本人 r1/STATUS.md、REPORT.md；W 仅新增未跟踪 Tests/AudioStageTests/RoomSlotHandoffTests.swift，SHA-256 `5c48a78e98fa098d68ff01e7b218449e55dff21ef6b8663d262e6e152ba98283`。复核 HEAD、status 和 diff --check；无 .build、.swiftpm 或同名链接。无生产接点变化，复用离线 Rig、原渲染器和双槽，隔离与失败收口见 REPORT。以上为运行前状态。

须 LEAD 复核已有 DEV 释放并指名单槽，用户在原会话明确槽号、无冲突及批准，复核状态、分支、HEAD、摘要、写集、残留及构建前置后方可一次前台 Release -j 1；不轮询。

D b2683bf03c01a64ab3cd2acb792545e7b87d0ce4 对 F 56fcd575e103cd5c53a2516b9541ee4bb47ae4af 限定区域 HEAD、索引、工作区无差异。W 分支、共库、0700、C 717149b7f4c4d73fcec53e1f54248f88bdb13787、两树及模板、夹具摘要符合合同；初始 clean，无 .build、.swiftpm 或目标文件及同名链接。

## 读参考测试前预注册

- 每链两份独立图。固定整分区，低电平脉冲，以不同符号/幅值区别两链与 A、B。稳态 A → begin 后 done=false → 真实短块仍未完 → 45ms 跨界回执及 B 指纹 → 手动 commit → 回收 → 新实例 A。提交前后都看输出，不能把 commit 写出的 true 当 DSP 完成。
- 反控：零回调保持未完成；真实 gate.enter、ticket、拒绝重入、关门不等于排空；提交后原租约内 collect=false、旧弱引用存活，leave 后 ticket 完成、collect=true、旧弱引用消失。无读者对照不应挂起。停图仅 drained 后清理，失败路径同样收口。无独立强持旧引擎。
- 单独切换空闲链，活跃链跨块延迟脉冲不得消失或串入错误指纹。候选提前完成、收早/收不掉、输出未切或误清均可证伪。只模拟租约，不宣称 DSP 并发、真实宿主取消/超时、最近意图或批量选择已验证。仅离线内存、无 handler/relay、HAL、AU、偏好或加载。
