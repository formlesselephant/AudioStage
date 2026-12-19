# AudioStage · 主会话控制台

**唯一调度者：AS-LEAD-01，用户指定的长期规划与审核会话。** 当前没有受托 INT。调度是用户唤起后的人工核对，不是后台监视。其他会话不得自行接管、修改本页或代表用户授权。

- 开发根目录 `/Users/elephant/Developer/experiments/AudioStage-v3.9-dev`，分支 `development/v3.9.0`。相邻 `AudioStage` 为旧回退工作区，不在那里执行本批任务。
- [里程碑与用户授权末条](../plans/post-v3.8.0/README.md) · [用户决策与 D1–D8](../plans/post-v3.8.0/decisions.md) · [风险与覆盖](../plans/post-v3.8.0/risks.md) · [RC 2 交付记录](../plans/post-v3.8.0/research/rc2/README.md) · [Phase 0](../plans/post-v3.8.0/phase0.md)。架构约束沿用路线图 ADR-01–12，不另建副本。
- [工程](../standards/ENGINEERING_SOP.md) · [交付](../standards/RELEASE_SOP.md) · [通用 SOP](../standards/ai-sop/README.md) · [主会话审核流程](../plans/post-v3.8.0/review.md) · [任务共同条款](../tasks/AUDIT_RULES.md)。
- **AS-039 Paused**：[八项审核与 D1 汇合](../plans/post-v3.8.0/rc2-review.md) · [DOC-3 交接复盘](DOCUMENTATION_PLAN.md) · [证据索引](../plans/README.md)。AUD 001–008 的 r1 均 Accepted，已归档，不重启。007 原稿留在原工作树，不暂存；复核见[双摘要](../tasks/AS-039-AUD-007/r1/REVIEW.md)。RC 2 仍阻塞，未授权验证、修复或发布。
- **下一步**：等用户决定是否先开 VAL-001。派工前另核准隔离路径、命令和资源窗口；批次以路线图末行与用户最新限制为准。用户偏好简报，只报结果、重要风险和需要决定的事；必要细节写进可接力的项目记录，追问再展开。

## 通用规范来源与回馈

独立维护库位于项目根目录的同级 `../AI-Collaboration-SOP/README.md`，为本机可选入口；没有该仓库时按已采用的[项目快照](../standards/ai-sop/README.md)执行。当前采用 3.0.0，项目提交 `06d9b26`，包树 `77ed8d38df4407d35b27f6f3c5a033cbdee287c5`。项目工程、发布、角色和音频安全规则留在本项目。

主会话在接收成果、批次收口、交接失败或跨项目争用复盘时主动筛选通用经验。值得推广时先提脱敏现象、反例、最小建议和验证办法，获本批批准后由用户转交。**AS-LEAD-01 和项目子会话不写独立库，包括 FEEDBACK.md。** 上游唯一 AI 写入者是用户指定的维护主会话，当前为 SOP-LEAD-01；由其另核逐批授权，批准转交不等于批准登记或改版。

项目内按用户授权调整本地流程，不需上游批准。首轮静态协作已复盘，未完成重载与集成试用。通用库更新不自动更新本项目快照，不向其他项目写入。运行中的任务沿用其委托版本。独立库入口只供主会话使用，不作为子会话必读依赖。

## 本批任务 · AS-039 · 任务书索引，不是运行状态

共同源码与测试快照 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`。每项 AUD、r1、LOAD-0；无任务间执行依赖。不再逐项抄写 Ready 与下一动作。运行事实看对应 `r1/STATUS.md`，交付看冻结报告，裁决看主会话审核单；对话交付由用户转交。每项只写自己 `r1/STATUS.md` 和 `r1/REPORT.md`，不写 Git 索引。无 r1 不等于工作失败。

| 建议分组 | 独立任务书 |
|---|---|
| 生产链路 | [001 安全与路由](../tasks/AS-039-AUD-001/BRIEF.md) · [002 实时与并发](../tasks/AS-039-AUD-002/BRIEF.md) · [003 DSP](../tasks/AS-039-AUD-003/BRIEF.md) · [004 AU 与持久化](../tasks/AS-039-AUD-004/BRIEF.md) |
| 系统与证据 | [005 性能与架构](../tasks/AS-039-AUD-005/BRIEF.md) · [006 测试可信度](../tasks/AS-039-AUD-006/BRIEF.md) · [007 历史对账](../tasks/AS-039-AUD-007/BRIEF.md) · [008 跨模块与发行](../tasks/AS-039-AUD-008/BRIEF.md) |

## 计划中的独立验证 · Proposed，未开放

[共同准入与隔离条件](../tasks/VALIDATION_RULES.md) · [VAL-001 音量与路由](../tasks/AS-039-VAL-001/BRIEF.md) · [VAL-002 档案、AU 与增益](../tasks/AS-039-VAL-002/BRIEF.md) · [VAL-003 RT 与 DSP](../tasks/AS-039-VAL-003/BRIEF.md) · [VAL-004 房间、素材与交付](../tasks/AS-039-VAL-004/BRIEF.md)。不沿用 AUD 委托，不预建 r1，不以任务书代替执行授权。

## 主会话恢复与检查进度

1. 核对用户最新限制、路线图末行、分支、Git 差异、固定快照与实际安装路径/版本。更换主会话须用户指定，旧负责人停止写入后才接管；无法确认则只读恢复，不抢占。先向用户汇报「基线与授权 / 已交未审 / 阻塞及未停进程 / 下一最小动作」，空白写未知。
2. 收到“检查进度”时仅核对本批实际存在的状态文件及冻结标记、摘要；仅用户撤回或消息发出不证明其他会话已停止。未完成不读草稿。缺状态、重号、停滞、基线不符或报告不匹配先查证，不动他人文件。区分任务执行与调度索引，未获写授权仅在对话汇报。
3. 允许按项验收已冻结材料，不向仍在执行的会话泄露结论。安全阻塞立即升级。全批冻结或获用户明确缩减范围后，才按[汇合协议](../plans/post-v3.8.0/review.md)出具总体判断。技术验收、集成、安装和发布各自核权。
4. 里程碑后只保留下一动作、重要结论链接、未决风险和待授权事项。交接丢失时从已提交记录和可核对产物恢复，不靠历史聊天补造授权。主会话更换用[交接模板](../standards/ai-sop/templates/HANDOVER.md)。
