# A1b.1 · 离线受保护交接技术验收

2026-12-27 16:35 +08:00 · [委托](BRIEF.md) `fbf510b` → `bd556067dec7627f14c22f0f5b47c2a17abcb36d`，隔离 INT 快进开发树，六个文件逐字节一致。**仅通过离线范围**。旧 RC 4 未动；回退点为 `fbf510b`，如需撤回以反向提交处理工程增量，不重置工作区。保留 `active/v310/AS-310-DEV-006-{D,V,P,M,INT}-r1` 和原始日志。T105–113 已收口，无未决告警，单作业计算结束。

## 正确性

- T105 实现，T106 先给独立失败判据，再扩展事务和悬挂读者；T107 核渲染与租约，T108 核离线测试范围，T109 假 AU 和 PCM，T110 双房间。主会话运行反例、修正交界并集成。T111 审所有权和重入，T112 审 PCM 与房间，T113 审恢复判据及独立纠偏。T111 再核最终六文件。运行、提交及本页由主会话执行，无第二人复跑。
- **原件和资源**：只用内存检查点、假 AU、合成 PCM 与 IR。候选封装一次性移交整图和清理权，反复丢弃旧包装不能撤配活动 AU。请求立即撤销旧播放资格，准备失败不摘旧资源；读者实际离开才收回。用弱引用、释放次数、双房间实例和再读证明，不靠任务取消、超时或只核引用存活。
- **输出**：模拟探测通过才提交。48 kHz 假 P、Q 在真实 `processIO` 内稳态分别 0.125、0.0625，Q 拉取后报错及后继块均检查调用、有限性和校准峰值上限，次块近零；全新 Q 重试确认恢复。探针自己挂接、保护并摘除，空槽静音不是宿主自动撤权证据。双房验证引擎身份、元数据和缺 Rtr 阻断，未测换图后的卷积听感。
- **有效意图**：从进入保护模式起禁旧 commit/save。绑定请求、连接、保护、宿主、AU 回读与检查点代次，写前再核；失败不改原字节和上次关联，不自动恢复旧声音。换图前、探测及写入时的竞争、取消、同 UID 重连、冲突后重建、24 轮故障与恢复和既有 1,000 次离线会话轮换均纳入。未声称持续负载或真机安全。

## 反例、修复与边界

1. 旧 9 套 88 项通过。V 在原基线独立复现 A→B→A 字节还原后预约仍有效，3 项仅此项失败。每写更换检查点代次，不靠轮询。INT `.build/evidence/red.swift` 保留原判据。
2. 首次扩展 100 项中 1 项失败：A 已撤权但仍在读取，空槽错误拒绝 B。移除重复前置检查，由原 RenderSlot 判断。保留 A 未退出时拒绝再换 C 的负控；另证不换 C 时 A 退出后 B 仍可读。未改共享 RT 原语。
3. T111 发现旧 AU 撤配重入；T109 补同 UID 与不同 UID 两个参数，修前均失败。先更新连接、撤销保护与票据再调用清理，清理返回不覆盖后来连接。两种均转绿。getter 重入不符合隔离工厂只读合同，不能把此合同套给真实插件。
4. A 卡住而 B 探测或写入失败时，最多保留退休 A 和不可读 B；等待时间无上限，不靠超时释放。该组合未单独计数。宿主须上报素材、保护及 Auto Level 换代；未上报的瞬时 AU 状态往返不保证识别。未接生产 IOProc、真实 AU、设备、磁盘、迁移或 UI。

## 复核定位

Swift 6.4.2，独立 `TMPDIR`、`CFFIXED_USER_HOME`、`--scratch-path`。两树 `.build/a1b-int-006/<模式>/evidence/`，调用 INT `.build/run-offline.sh`，`swift test -c release -j 1 --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`，消毒器分别加 `--sanitize address` 或 `--sanitize thread`。最终 filter `AudioStageTests\.(AURequestRecoveryTests|FinalOutputTests|AUPullBoundaryTests|GainIntentTests|PresetBoundaryTests|PresetSessionTests|PresetRoomsTests|RoomSelectionTests|RenderLifetimeTests|PresetHandoffTests)/`。INT 三模式各 10 套 101 项，开发树 Release 同范围通过；两树 `swift build -c release -j 1 --arch arm64` 通过。CLT 搜索路径警告仍在；非全目标验证。

| 树 / 日志 | SHA-256 |
|---|---|
| INT release/red.log | `8bdb465705094b9d5d58f1d08ea6b7ade35cce7666e7b5f54cb2258cb3e2ff61` |
| INT release/extended.log | `dff3008fb21809775874afd60a29763e7c11e42a93217cb6bd51c07fd4064de3` |
| INT release/reentry-red.log | `ba0b8d594db67a535387a17d9bca996176d5b76cc8a881d7c0ae37525a203deb` |
| INT release/final.log | `bda4e1ffe1911ca7fa21ffcc1e01c18e56f6fc425e96b975317b20bdb67fd0cf` |
| INT address/final.log | `aaf92c48d427ab0e2c345558f588082e70eb391a303edd29cd88765686a1f12a` |
| INT thread/final.log | `9d158fda4f579c24b883b08d9c9b71eb4ca35b4ba3d3f9daeffc026d34189ee0` |
| INT release/final-build.log | `835cb91fa03472fae52bcb817f05e4515905f09e80f908217cd5534f88d7b697` |
| 开发 release/final.log | `48577e041c37022730a1b561b25d29d171d29f871d47ca7b3e47da6096ab9bd3` |
| 开发 release/final-build.log | `a5331564554eab334fce82af9c07739967945555254a4066cf37540fe2589120` |

## 独立纠偏与下一步

目标是省心安全换耳机，不是增加图轮换能力。模拟交接不能代替真实快切。保留已有单读者和一个退休位，不另造调度框架；真实接入优先比较停门排空后一次切换，不追求并行换图。删去重复准入检查，保留明确失败及恢复对照。建议下一批 A1b.2 先用假宿主验证真实控制路径的撤权、首块及换图失败，特别是探针不代替宿主建立静音。约 23 分钟本批现场跨度含审查与构建，非纯计算；下一批离线首个闭环粗估 30–60 分钟 AI 工作时间，首个接点验证后重估。未获开工、真机或安装授权。
