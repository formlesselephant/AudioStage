# AS-039-VAL-042 r1 · G1 离线回归准入

AS-LEAD-01 指名非作者，严格只读 LOAD-0。用户已准 G1 离线验证，未准设备、真机、真实 AU、应用、用户配置、联网或安装。本轮仅静态鉴别，不运行测试或构建。开发树 D `development/v3.9-dev`，以固定提交 `ee86d2e82abf7a22f21ba62615d080107f86a5cb` 为受审版本。只允许 AGENTS、本页，以及该提交的 Package.swift、Tests/AudioStageTests、Sources/AudioStage 源码。只读 Git `GIT_OPTIONAL_LOCKS=0`，禁外部 diff。禁其他文档、任务、工作树、个人材料、写文件或再派。先形成独立拒绝判据，再核代码。遇风险即时告警。

请在不运行的前提下找出普通 Release 全套测试中哪些会实际触碰真实服务、AppKit、HAL、AU、偏好、网络、非测试临时目录、用户文件，或属于独占耐久/性能；区分发现和测试体，不能假定 HOME 能隔离偏好。给出可安全执行的明确套件/过滤建议、必须另批或隔离项及关键证据路径行号。重点避免错放，不作全量质量审计。仅对话中文短报告，末行 FROZEN AS-039-VAL-042 r1 ee86d2e；主会话核回执。