# AudioStage Documentation Hub

English | [简体中文](#文档总导航)

The guides describe `v3.11.0`, still in development; the latest public release is `v3.8.0`. Development plans, candidate observations and engineering decisions below are not release announcements. Contributors: start with the [role-specific entry point](../AGENTS.md).

| Reader | Start here |
|---|---|
| Listener | [English guide](guides/COMPLETE_USER_GUIDE.md) · [中文指南](guides/COMPLETE_USER_GUIDE_CN.md) — v3.11.0, in development |
| Maintainer | [Design and evidence index](plans/README.md) · [Product decisions](plans/post-v3.8.0/decisions.md) · [Evidence gaps](plans/post-v3.8.0/risks.md) |
| Project lead | [Control desk](management/CONTROL.md) for dispatch, recovery and holds |
| Assigned worker | [Role-specific instructions](../AGENTS.md) first. Independent reviewers should not follow the history links below. |

## Documentation Map

### User Guides (`guides/`)
| Document | Description |
| :--- | :--- |
| [Complete User Guide (EN)](guides/COMPLETE_USER_GUIDE.md) | 3-layer guide: Layer 1 Rendering Architecture & Principles, Layer 2 Basic Setup, Layer 3 Advanced Operations & Complete Options Reference |
| [全流程使用与进阶教程 (中文)](guides/COMPLETE_USER_GUIDE_CN.md) | 三层递进教程：第一层渲染架构与原理、第二层基础配置与日常操作、第三层进阶操作与全选项详解 |
| [Headphone EQ AI Prompt Guide](guides/HEADPHONE_EQ_AI_PROMPT_GUIDE.md) | Prompts & engineering guardrails for fitting minimum-phase B&K 5128 `ZL Equalizer 2` presets with AI |
| [Headphone A/B Matcher Guide](guides/HEADPHONE_AB_MATCHER_GUIDE.md) | Real-time phase-coherent dual-headphone A/B tuning SOP, 15-band Delta EQ, shortcuts, and refit workflow |

### Acoustic Standards & Engineering (`standards/`)
| Document | Description |
| :--- | :--- |
| [Acoustic Calibration & BRIR Standard (v1.2-final)](standards/ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md) | Two-layer Route B architecture, B&K 5128 target curve, 8 objective BRIR acceptance checks, and 9 production presets |
| [BRIR Production Spec (v3.3.3 Archive + v3.7.0 Notes)](standards/BRIR_PRODUCTION_SPEC.md) | Deterministic MIMO BRIR DSP pipeline, HeSuVi 14ch / Atmos 22ch channel maps, and acoustic measurement archive |
| [Project Playbook](standards/PROJECT_PLAYBOOK.md) | Architecture, safety boundaries and handoff rules |
| [Portable collaboration SOP](standards/ai-sop/README.md) | Roles, evidence, resource coordination and reusable handoff templates |
| [Project control desk](management/CONTROL.md) | Lead session, task briefs and independent review dispatch |
| [Engineering SOP](standards/ENGINEERING_SOP.md) | Development authorization, regression tests, local Git and handoff |
| [Release SOP](standards/RELEASE_SOP.md) | RC installation, rollback, user acceptance and formal release |

### Experimental Reports (`reports/`)
| Document | Description |
| :--- | :--- |
| [Phase 1 Headphone Calibration Log](reports/PHASE1_HEADPHONE_CALIBRATION_LOG.md) | Full TMA-2 (`E08` / `E04`) vs. `APM2` calibration log, final PEQ parameters, and physical acoustics analysis |
| [Step 2 BRIR Blind Test Guide](reports/STEP2_BRIR_BLIND_TEST_GUIDE.md) | Cross-headphone single-blind A/B evaluation protocol for Stereo & Dolby Atmos 7.1.4 BRIRs |
| [Step 2 BRIR Blind Test Report](reports/STEP2_BRIR_BLIND_TEST_REPORT.md) | Unanimous 4/4 single-blind listening results that finalized the production BRIR standard |

### Design Plans (`plans/`)
| Document | Scope |
| :--- | :--- |
| [Post-v3.8.0 roadmap & handoff](plans/post-v3.8.0/README.md) | Milestones, architecture decisions and historical progress. See the [evidence index](plans/README.md) for the applicable version. |
| [PLAN_V3_8.md](plans/PLAN_V3_8.md) | v3.8.0 lookahead peak limiter, Auto Clip Guard, load-time Center 0° symmetrization, and 5:3 Center Focus upgrade |
| [PLAN_V3_6.md](plans/PLAN_V3_6.md) | v3.6 gain staging, Signal Monitor, and per-device profiles |
| [PLAN_ATMOS_SILENCE.md](plans/PLAN_ATMOS_SILENCE.md) | Atmos silence/auto-switching diagnostics and resolution |

## 文档总导航

使用指南描述开发中的 v3.11.0，最新公开版本是 v3.8.0；开发计划和候选观察不代表已发布功能。新会话先按 [AGENTS](../AGENTS.md) 选择阅读范围。

- **主会话接手**：[控制台与任务索引](management/CONTROL.md) → [路线图最后一条](plans/post-v3.8.0/README.md)核对阶段许可 → [汇合与验收](plans/post-v3.8.0/review.md)。[文档适配与演练](management/DOCUMENTATION_PLAN.md)记录本次改造。
- **受托执行者**：只按 [AGENTS](../AGENTS.md) 进入本人任务，按需选用[本项目的协作模板](standards/ai-sop/README.md)。独立审查者不从本页继续读历史结论。

- **新手初次上手**：直接阅读 [全流程使用与调校教程 (中文)](guides/COMPLETE_USER_GUIDE_CN.md)（或 [English Complete Guide](guides/COMPLETE_USER_GUIDE.md)）。
- **想为自己的耳机制作精准校准 EQ**：阅读 [耳机校准 EQ AI 制作指南](guides/HEADPHONE_EQ_AI_PROMPT_GUIDE.md)，有参考耳机时可配合 [Headphone A/B Matcher 使用指南](guides/HEADPHONE_AB_MATCHER_GUIDE.md) 进行双机同步实耳微调。
- **深入了解声学标准与 BRIR 制作**：查阅 [声学校准与 BRIR 标准](standards/ACOUSTIC_CALIBRATION_AND_BRIR_STANDARD.md) 与 [BRIR 制作工程规范](standards/BRIR_PRODUCTION_SPEC.md)。
- **继续 v3.8.0 后的规划**：先读 [路线图与接力状态](plans/post-v3.8.0/README.md)。已确认的产品边界与待决事项分列在[用户决策登记册](plans/post-v3.8.0/decisions.md)，不要按早期研究问题推断当前结论。
- **参与开发与构建**：查阅 [项目开发手册](standards/PROJECT_PLAYBOOK.md) 与 [设计方案索引](plans/README.md)。
