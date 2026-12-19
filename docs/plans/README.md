# 设计与证据索引

[文档中心](../README.md) · [主会话控制台](../management/CONTROL.md) · [路线图与 ADR](post-v3.8.0/README.md) · [已定与待决](post-v3.8.0/decisions.md) · [风险及未覆盖项](post-v3.8.0/risks.md)

供负责人、维护者按问题查证。**独立审查者从 [AGENTS](../../AGENTS.md) 分流，不从这里开始。** 计划写的是目标，阶段单记录当时结果，决策册界定用户批准的范围；三者都不替代本轮授权。

## 当前候选：v3.9.0 RC 2

| 想核对什么 | 证据入口 | 阅读边界 |
|---|---|---|
| 版本、验收与回退 | [RC 2 日用候选、离线耐久与安装](post-v3.8.0/research/rc2/README.md) · [RC 1 脉冲及预算](post-v3.8.0/rc3901-checklist.md) | 交付快照不是此刻的运行状态；长测和短测分开，不外推到所有设备 |
| 听觉安全、实时与路由 | [S1](post-v3.8.0/01-safety.md) · [S2](post-v3.8.0/02-realtime.md) · [S3](post-v3.8.0/03-routing.md) → [Alpha 1](post-v3.8.0/alpha1-checklist.md) · [Alpha 2](post-v3.8.0/alpha2-checklist.md) | 区分初始问题、候选设计、已交付保护和硬件未覆盖部分 |
| 最终保护、延迟与旁路 | [S4](post-v3.8.0/04-dsp.md) → [Alpha 3.1](post-v3.8.0/alpha31-checklist.md) · [4.1](post-v3.8.0/alpha41-checklist.md) · [4.2](post-v3.8.0/alpha42-checklist.md) · [4.3 比较](post-v3.8.0/research/alpha43/README.md) | 比较过的方案未必投产 |
| 调音、校准与增益 | [A1–A6 回填表](post-v3.8.0/research/audio.md) → [Beta 1.5](post-v3.8.0/beta15-checklist.md) · [Beta 2.3](post-v3.8.0/beta23-checklist.md) · [Beta 3.1](post-v3.8.0/research/beta31/README.md) · [3.2](post-v3.8.0/research/beta32/README.md) · [3.3](post-v3.8.0/research/beta33/README.md) | EQ 静态近似不是真实插件测量；多声道相对响度另查 R-12，不重开已定调音 |
| 验证与复审方法 | [验证协议](post-v3.8.0/validation.md) · [主会话汇合](post-v3.8.0/review.md) | 有历史通过记录不等于当前已独立复核；禁读范围按委托执行 |

## 后续产品与工程计划

[协作适配与迁移顺序](../management/DOCUMENTATION_PLAN.md) · [v3.10 产品定义](post-v3.8.0/phase0.md) · [S5 预设与增益](post-v3.8.0/05-au-gain.md) · [S6 功耗、界面与重整](post-v3.8.0/06-performance.md) · [U1–U5 界面研究](post-v3.8.0/research/ui.md) · [暂缓与独立项目](post-v3.8.0/deferred.md)。先看决策节点，再看候选；计划不等于已交付功能。

## 历史资料 · 保留原位置

- [v3.8.1 RC1](post-v3.8.0/rc1-checklist.md) 属旧回退线。`rc1-checklist.md` 不是 v3.9 RC 1；旧线其他 RC 验收记录按路线图中的历史提交定位，不在开发分支猜文件名。
- [v3.8.0 设计](PLAN_V3_8.md) 的 `Confirmed` 只指当时方案；[更早的 Atmos 诊断](PLAN_ATMOS_SILENCE.md) 不产生新的采集或设备授权。
- [v3.6 规划](PLAN_V3_6.md) 记录旧版选择。原文中的 `Sources/…` 与 `Package.swift` 是仓库根相对路径，可从[源码根目录](../../Sources/)及[包清单](../../Package.swift)定位同名文件，不据此认定今天仍使用旧实现。
