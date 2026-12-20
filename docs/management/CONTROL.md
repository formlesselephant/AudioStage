# AudioStage v3.9 RC 3 · 主会话控制台

**G0E 已恢复，8 / 9 项证据已验收。** 最后一项 DEV-029 已备妥，尚未确认领取。未授权生产修复、真机诊断、安装或发布。

最近核验：2026-12-20 22:18 +08:00 · 开发树 `development/v3.9.0` · `e1f8b94`。唯一调度者 AS-LEAD-01，未委派 INT。人工核对，不是后台监视。

## 现在需要你做什么

若尚未发送，请按[协作看板](../tasks/RC3_G0E.md)确认资源后仅转发 029 一次。若已发或不确定，不重发；由主会话先查收。

## 阶段概览

| 任务 | 已核实的进展 | 下一步或缺口 |
|---|---|---|
| [DEV-028 · r1](../tasks/AS-039-DEV-028/r1/REVIEW.md) | 局部证据已验收，停写并释放 B | P02 补拒选判据，不重开旧轮 |
| [DEV-029 · r1](../tasks/AS-039-DEV-029/BRIEF.md) | 已核 [023 读取约束](../tasks/AS-039-DEV-023/r1/REVIEW.md) 和 028 交接 | 用户转发后查本人回执；A 不自动复用 |
| [G0 收口](../plans/post-v3.8.0/rc3903-queue.md) | 既有证据按适用范围复用 | 逐包评估 G1，生产修复另核授权 |

## 任务详情

- **路由** · R-13 尚未确定真机原因。不推断外放意图，不纳入手选 BlackHole 情景。已确认 028 停写，029 独占隔离树的控制器 AU 段与插件管理器接点，不沿用路由改动。
- **保全** · 保留 G0E 隔离树与日志、AUD-007 原稿和 VAL-001 两份原件。见 [AUD-007 核验记录](../tasks/AS-039-AUD-007/r1/REVIEW.md)及 [VAL-001 核验记录](../tasks/AS-039-VAL-001/r1/REVIEW.md)。本次核对时，工作区另有一处 RES-013 历史文案的未提交改动。原样保留，不纳入本批提交。

[工作树](WORKTREES.md) · [用户决策](../plans/post-v3.8.0/decisions.md) · [路线图与 ADR](../plans/post-v3.8.0/README.md) · [风险与覆盖](../plans/post-v3.8.0/risks.md) · [RC 3 计划](../plans/post-v3.8.0/rc3903-plan.md) · [后续 Phase 0](../plans/post-v3.8.0/phase0.md)

## 主会话恢复与检查进度

1. 从[开发树入口](../../AGENTS.md)核身份、最新限制、告警与未决事项；核实际基线和差异。换人要用户指定且旧负责人停派停写，未确认只读。汇报基线与授权、已交未审、阻塞与未知占用、下一最小动作。
2. “检查进度”只核对应轮次状态、冻结标记和摘要，不读半稿，不顺带验收、签发或归档。发现重号、停滞、失联、摘要不符先查证，不动他人文件。收讫不等于授权恢复；普通阻塞也要明确由谁转达、何时再看。
3. 按[工程 SOP](../standards/ENGINEERING_SOP.md)逐项审核，不向独立执行者泄露判断。全批冻结或用户明确缩减范围后才按[汇合协议](../plans/post-v3.8.0/review.md)作总体判断。技术验收、集成、[交付与发布](../standards/RELEASE_SOP.md)分别核权。
4. 用户看板只列**获准开放、条件仍满足且确认未发**的委托。每项一条，公共启动目录只写一次；不转发整页。已发、失效或不明即撤下入口；无权改页时立即提醒勿重发。控制台只记依据、责任人与回看条件，不复制执行台账。

## 历史索引 · 不再开放

[静态审核与汇合](../plans/post-v3.8.0/rc2-review.md) · [RC 2 交付](../plans/post-v3.8.0/research/rc2/README.md) · [文档复盘](DOCUMENTATION_PLAN.md) · [G0 首批合同](../tasks/RC3_G0.md) · [G0 至 G0D 归档](WORKTREES.md)

<!-- 以下是为保留既有未提交差异而留存的 G0 历史原文，全部失效，禁止转发或执行。

- [静音](../tasks/AS-039-DEV-001/BRIEF.md)：`委托 AS-039-DEV-001 r1。按 RC3_G0 和 BRIEF 先登记，仅写本人测试和交接。确认无其他重载，批准并行 LOAD-2 A，运行点名红测，冻结即停。`
- [路由账本](../tasks/AS-039-DEV-002/BRIEF.md)：`委托 AS-039-DEV-002 r1。按 RC3_G0 和 BRIEF 先登记，仅写本人测试和交接。确认无其他重载，批准并行 LOAD-2 B，运行点名红测，冻结即停。`
- [测量](../tasks/AS-039-DEV-005/BRIEF.md)：`委托 AS-039-DEV-005 r1。按 RC3_G0 和 BRIEF 先登记，仅写本人测试和交接。确认 A/B 无异常、无其他重载，批准第三槽 LOAD-2 C，运行点名红测，冻结即停。`
- [存储](../tasks/AS-039-DEV-003/BRIEF.md)：`委托 AS-039-DEV-003 r1。按 RC3_G0 和 BRIEF 先登记，仅 LOAD-1，写本人测试草案及接缝建议，禁编译和修改生产，回传状态及报告后停止。`
- [耳机拔出](../tasks/AS-039-RES-013/BRIEF.md)：`委托 AS-039-RES-013 r1。按 RC3_G0 和 BRIEF 先登记，仅 LOAD-0 静态研究，只写本人状态和报告，冻结即停。`
- [AU](../tasks/AS-039-RES-004/BRIEF.md)：`委托 AS-039-RES-004 r1。按 RC3_G0 和 BRIEF 先登记，仅 LOAD-0 静态研究，只写本人状态和报告，冻结即停。`
- [DSP](../tasks/AS-039-RES-006/BRIEF.md)：`委托 AS-039-RES-006 r1。按 RC3_G0 和 BRIEF 先登记，仅 LOAD-0 静态研究，只写本人状态和报告，冻结即停。`
- [房间](../tasks/AS-039-RES-007/BRIEF.md)：`委托 AS-039-RES-007 r1。按 RC3_G0 和 BRIEF 先登记，仅 LOAD-0 静态研究，只写本人状态和报告，冻结即停。`

历史原文结束。 -->

AUD 与 VAL 001–008 r1 均已归档，任务书与原判断按完整编号回查。`STATUS.md` 管执行事实，`REPORT.md` 管证据，`REVIEW.md` 管裁决。

[001 路由](../tasks/AS-039-VAL-001/r1/REVIEW.md) · [002 存储](../tasks/AS-039-VAL-002/r1/REVIEW.md) · [003 RT](../tasks/AS-039-VAL-003/r1/REVIEW.md) · [004 房间](../tasks/AS-039-VAL-004/r1/REVIEW.md) · [005 AU](../tasks/AS-039-VAL-005/r1/REVIEW.md) · [006 增益](../tasks/AS-039-VAL-006/r1/REVIEW.md) · [007 DSP](../tasks/AS-039-VAL-007/r1/REVIEW.md) · [008 分发](../tasks/AS-039-VAL-008/r1/REVIEW.md)。[共同规则](../tasks/VALIDATION_RULES.md) · [执行合同](../tasks/VAL_EXECUTION.md)。

本轮委托已全部失效。006 的工具确认超时曾中断 Guard，已保留状态并在重新授权后接续，未重跑 Match。008 只读输出超限留下工具日志提示，未访问或清理。下一批应限制输出、明确资源释放及恢复，不能由本次成功回传推断自动通知已实现。

## 通用规范来源与回馈

[本地协作约定](../standards/PROJECT_PLAYBOOK.md#协作约定) · [原始项目快照](../standards/ai-sop/README.md) `06d9b26`。本地适配不自动同步上游或其他项目。

**原始通用 SOP 始终只读。** 主会话和子会话都不写维护库、发行目录或 `FEEDBACK.md`。复盘发现通用问题时，仅在对话给出脱敏现象、反例、最小建议与验证办法。每批须先获用户明确确认，再由用户决定是否转交 SOP-LEAD-01；确认转交不等于授权登记或改版。
