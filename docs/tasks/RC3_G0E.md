# AudioStage v3.9 RC 3 · G0E 协作看板

**8 / 9 项证据已验收。** 最后一项 DEV-029 已备妥，尚未收到领取回执。

最近核验：2026-12-20 22:18 +08:00 · 核对审核记录与独立工作树，非实时监控。

## 现在需要你做什么

若尚未派发，确认没有其他重载、A 窗口仍空闲后，从 `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev` 开一个新 Pi 会话，只发下面这一条。不要附主会话历史或整页看板。若已发或不确定，不重发，请主会话查收。

```text
委托 AudioStage AS-039-DEV-029 r1。仅从 ~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev 开始。先只读核身份、路径、AGENTS 和 docs/tasks/AS-039-DEV-029/BRIEF.md；用 git --no-optional-locks ls-tree HEAD 及 diff 核任务书 blob 1f6ee861b4c2712fb68f72e07e9a7cb467ac0005、其余指定规则对 F=e1f8b9494a8cd80a839e56d312c5362a705264dc 不变。身份或版本不符零写入，向我报告。允许按合同排他登记本人 r1/STATUS.md 和 REPORT.md，技术核验通过后仅在专属树做点名隔离验证。确认无其他重载、A 未占用，批准 LOAD-2 A 单前台 -j 1。禁业务修复、真实 AU 和设备操作。阻塞即报，冻结释放后停止。
```

## 阶段概览

| 任务 | 已核实的进展 | 下一步或缺口 |
|---|---|---|
| 021–027 · r1 | 已验收 7 项 | 保留原证据，不因换版重跑 |
| DEV-028 · r1 | 路由身份与拔出事件的隔离证据已验收 | 真机原因未定，P02 仍需整改 |
| DEV-029 · r1 | AU 请求与恢复待领取 | 核对最后选择、实际执行插件与双耳输出 |

## 任务详情

- [DEV-028 审核](AS-039-DEV-028/r1/REVIEW.md) · 已停写，不再发送旧委托。迟到请求只在指定模型中复现。
- [DEV-029 任务书](AS-039-DEV-029/BRIEF.md) · 新会话提交后由主会话核稿。G0 按包评估，G1 生产修改另需授权。

[主会话控制台](../management/CONTROL.md) · [阶段队列](../plans/post-v3.8.0/rc3903-queue.md) · [路线图](../plans/post-v3.8.0/README.md)
