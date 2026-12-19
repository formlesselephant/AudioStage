# AudioStage · SOP v3.0 接力入口

先核对当前用户要求、角色、工作区和授权。中文简洁回复，应用纯英文。引用文件用可点击绝对 file 链接。图用 Mermaid，优先 flowchart LR，节点单行双引号，无括号和 HTML。

## 按角色分流

- **AS-039-AUD-001 至 008 子会话**：用户明确发出单项委托后才执行。先读 [审查共同规则](docs/tasks/AUDIT_RULES.md) 和 `docs/tasks/<完整任务编号>/BRIEF.md`，按其最小阅读集核对手册与 SOP。不要读取其他任务、控制台或主会话汇合材料。只有 007 可看规定的历史。源码只读；只有明确允许回传才能在本人指定轮次写报告和状态。无提交、测试、安装或发布权限。
- **其他子会话**：按任务书读取项目约束与必要阶段卡、[通用协作 SOP](docs/standards/ai-sop/COLLABORATION_SOP.md)和相应专属 SOP。材料或权限不明先停；不替主会话签收、合并或扩大范围。
- **项目主会话及正常维护**：先读[控制台](docs/management/CONTROL.md)、[开发手册](docs/standards/PROJECT_PLAYBOOK.md)、[工程 SOP](docs/standards/ENGINEERING_SOP.md)、[交付与发布 SOP](docs/standards/RELEASE_SOP.md)、[路线图末条](docs/plans/post-v3.8.0/README.md)，按任务查[协作与审核规范](docs/standards/ai-sop/README.md)及各阶段卡。恢复会话核对环境、Git、实际安装及运行版本，不把旧记录当现场。新会话不自动取得主会话身份。

## 所有角色的边界

- 本轮明确限制优先。只读、规划、文档任务不隐含开发、安装或试验；缺工具先问。保护用户改动、配置、原始 WAV 和个人素材。不得自行放音、切设备、写音量或扩大历史数据许可。
- 获批工程到交付节点，由主会话或唯一受托 INT 按 SOP 验证、本地提交、备份、安装并启动。**停在真机测试前**指核对路径、版本、PID 后等用户体验。只编译或不中断时跳过安装，活动音频或异常路由先停。
- 重大阻塞、架构变化、听感或 UI 取舍先确认。验收不等于发布授权。远程推送、正式标签和公开发布须明确授权；不擅自重写历史。
