# AudioStage · v3.10 A1b 主会话交接快照

2026-12-27 +08:00 · 移交方 AS-LEAD-01 · **交接准备已获同意，继任者尚未指定。** 用户在 `773f638` 后对「现在开始正式的 Leader 换任交接」答「ok」。这不是任命、开放开发或批准真机操作。旧 [upgrade-handover](upgrade-handover.md) 是历史归档，不使用其启动词。

## 接手顺序

1. 在 `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev`，核 `development/v3.9.0`。先读 [AGENTS.md](../../AGENTS.md) 和其指定的个人偏好、[控制台](CONTROL.md)、[决策登记册](../plans/post-v3.8.0/decisions.md)。`docs/ai` 两页只有指路作用。候任会话不是子任务，首次仅做获准的只读核对。
2. 核 [开发手册](../standards/PROJECT_PLAYBOOK.md)、[工程](../standards/ENGINEERING_SOP.md)、[交付](../standards/RELEASE_SOP.md)、[协作交接](../standards/ai-sop/COLLABORATION_SOP.md#主会话压缩与交接)；[路线图末条](../plans/post-v3.8.0/README.md)、[完整计划](../plans/post-v3.8.0/v310-plan.md)、[S5](../plans/post-v3.8.0/05-au-gain.md)、[延期清单](../plans/post-v3.8.0/deferred.md)及下列证据。项目使用 v4.3.0、自适应交接；同时最多 6 个子任务，受限材料先裁剪。不要用压缩摘要、旧派发词或历史任务恢复权限。
3. 比对实际 HEAD、暂存、工作区、工作树和可核的任务停写凭据。核不到的动态状态标未知。只在对话报告，**等用户明确指定本会话接任，并确认原负责人已停派停写**。原负责人以交接提交后的最终回执确认停写，不以本文件代替。空窗期紧急停令由用户追踪。任命、复工、进入真机分别判断。

## 固定断点与证据

工程 `faa89919afb923fd2a7c46d9490ca4851fc500fc`；验收 `773f638406c911d23a49818d4a832ca49439d611`。本交接提交只改文档；按用户转发的交接 SHA 核对，不要求 HEAD 等于工程提交。`git diff faa8991 HEAD -- Sources Tests` 在交接时应为空。

| 事实 | 依据与边界 |
|---|---|
| 预设模型、内存检查点 `bc50be1` | [DEV-001](../tasks/AS-310-DEV-001/REVIEW.md)；不是个人数据迁移。|
| AU 异常首关 `5c7c4b1` | [原始反例](../tasks/AS-310-DEV-002/REVIEW.md)、[修复和裁决](../tasks/AS-310-DEV-003/REVIEW.md)。T090/T093 已处置；插件内部漏处理与合法直通不可区分的情况由用户明确排除，不等于修好。宿主错误与丢校准仍须保护。|
| 假 AU 候选 `4433947` | [DEV-004](../tasks/AS-310-DEV-004/REVIEW.md)；真实 AU 尚不接入，未证明 ZL EQ 兼容。|
| 双房间和整链准备 `faa8991` | [DEV-005](../tasks/AS-310-DEV-005/REVIEW.md)。T099–103 均收口，T101 版本告警经冻结复核解除。两树各 8 套 77 项定向 Release、arm64 构建通过。交接只复核记录和四份日志摘要，没有重新跑测试。|

承诺是**准备失败不改现役**。没有实际切换、换图后回滚、磁盘持久化、真实插件、个人素材或听感证据。旧播放链仍在与 `PresetSession.applied` 是否有值不是一回事；`readySound()` 不是发布许可证，`commit` 不能绕过准备预约。`PresetPreparationContext` 依赖未来宿主在路由、保护、素材、Auto Level 改变时更换代际；同步工作无法抢占，检查点目前只比较字节。真实插件不可直接套用假工厂的无副作用假设。

## 现场保护与失效授权

- 截至交接前，开发树索引为空，工程与测试无未提交改动。已有 4 项跟踪差异：`docs/management/CONTROL.md` 的 RES-013 历史行（内容含错号旧指令，勿执行）、`docs/plans/post-v3.8.0/` 下的 `research/audio.md`、`research/ui.md`、`risks.md`。5 项未跟踪：同计划下 `research/brir-rooms-review.md`；`docs/tasks/` 下 `AS-039-AUD-007/r1/REPORT.md`、`AS-039-DEV-044/r1/seam.patch`、`AS-039-VAL-001/r1/{REPORT,STATUS}.md`。不清理、覆盖、打包暂存或借交接纠错。是否另有备份未知。
- 旧开发委托均无续写权。DEV-001 至 005 的 `active/v310` 隔离树、`.build/evidence`、开发树 `.build/a1b-int-*`、原始失败日志与 `.pi` 留存；详见各验收单和[工作树规则](WORKTREES.md)。未授权回收。旧 DEV-029 r1 发送史未知且命令作废，r2 的 `RESUME-01` 已使用；旧 Apple 组件、隐藏面板及采样许可不得重放。未能证明仍有效的一次性许可一律停用。后续在途、负载、进程和设备占用须按权重核，不从空槽或旧 PID 推断。本轮没有启动后台工程作业；未探测设备或外部会话。
- 日用保留 [RC 4 390.0.11](../plans/post-v3.8.0/v39-closeout.md)，不是发行许可；[既有交付回退](../tasks/RC4_HANDOFF.md)仅作记录。不得借接手安装、退出应用、放音、动个人配置/WAV、切设备、改音量或路由、发数据、推送、打标签、发布。缺工具先问，不重置开发树。SOP 纠偏反馈已获同意，实际送达未核，不重复发送或擅改通用规范。

## 接任、复工分别确认后

建议下一小步：只读梳理 **S5.1–3 受保护交接**，先列出“旧链仍有效 → 候选准备 → 切换前复验 → 渲染确认 → 存档与旧资源退役”的提交点和逆序失败对照，重点核写失败、同 UID 重连、乱序完成、旧图排空与断连撤权。先模拟，不能先显示成功。重大架构或听感选择先问用户。下一任务未签发；不要从本页直接派工。

- [冻结产品行为](../plans/post-v3.8.0/phase0-closeout.md)：耳机拥有 EQ、两种房间、各自尾长、空间模式、Focus、Wide；两项软件增益归 DAC，硬件音量、静音和固定放行不继承。手动保存，未知归属旧 EQ 不自动套用。应用纯英文、音乐优先，不重开预览。保留多声道监视、直接增益滑块、控件对齐、统一置顶和无箭头菜单。
- 后续仍有 A1b 持久化、迁移和原生入口；A2 Match/Guard 与 D4；B1 性能与 D5、B2 状态、B3 原生 UI/D6、B4 整理/D7、RC/D8 独立回归与耐久。保留 v3.9 真实恢复、校准、连续性和发行缺口。[BlackHole 替代研究](../plans/post-v3.8.0/phase0-routing.md)另案，不阻塞预设。阶段验收不自动开放下一阶段。

## 发给新会话的第一条消息

```text
只读接手 AudioStage，暂不接任。先读开发树 AGENTS.md，按其中的主会话恢复顺序核对偏好、控制台、用户决策、规范、完整路线图和延期项，再核 docs/management/leader-handover-a1b.md 及所指验收证据。仅用只读方式核对分支、HEAD、工作区和交接断点。报告你的候任角色、已读入口、基线、受保护改动、已验与未验、停写凭据、授权缺口及下一最小动作。未获我明确指定接任并确认原负责人停派停写前，不写入、不派工、不启用插件、不构建测试、不操作应用或设备、不复工。只在对话回答。
```