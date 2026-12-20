# AS-039-DEV-014 r1 · Accepted · 2026-12-20

AS-LEAD-01 · 仅接受 P01 E2 场景与草案，**不批准原样运行或整体改造 AppController**。核 [报告](REPORT.md) `bdf3e285b8ab4aaad14571a6b9e186aa11e67af7596e8326b93dc76db33e371d`、状态、冻结行、W/C `717149b` 及草案摘要。20+8 是设计量，运行 0，未占窗口。

- AppController 521–548、1463–1504 对照真实 transition：先调用非保留停图，不能仅在 finish 拦截。草案区分 29 秒取消、30 秒真实触发、授权、失败和旧票，回查实际假 Tap 而非只看 UI。VirtualReceiverManager 116–129 及 318–333 的 seed 和换代回调分别验证；额外 .02 区分代号拒绝与缓存命中。
- **执行前阻塞**：草案 130 构造 AudioPipelineCoordinator 即在 47–52 调 installWetResetHandler；RealtimeRenderEngine 134–135 → RenderEvents 35–39 会起 relay 线程。没有首信号 handler 不等于没有事件线程。先核本测试不需 wetReset，隔离注册或提供可验证退出汇合；不得留下线程或启用默认 HAL、偏好、插件、窗口等 eager 服务。峰值正控须分离输入和输出哨兵，核 processIO 状态、全块有限且确实写入，避免预填 .125 假阳性。重用已审 StoreValues，保留 Bool/Float setter，不再建第二套 PreferencesBacking。
- 分拆计时到期、镜像外部 IO 两个最小接点，保留真实 gate/退役与 generation。未授权期间要求保护不断，不将所有内部对象必须保持运行或必须重排计时当成唯一策略。先复现原路径再审修复。未验证系统直通。
