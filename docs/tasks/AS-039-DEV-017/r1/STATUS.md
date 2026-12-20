AS-039-DEV-017 r1 · Submitted · REPORT.md 已冻结，SHA-256 96e994dc6fc9eb143bd098c3e05c2f40b2e55116e35c930dd4b02f81f8f18482。
用户批准的 LOAD-2 A 已释放，前台 -j 1 已退出，无后台遗留。仅 MirrorGenerationTests，退出 1，10 初态中晚到降幅与静音 4/4 被覆盖，6/6 对照正常，新旧代探针及解除 10/10 通过。仅复现，未修复，W 保留待审。

预注册（未读参考测试）：D 56b5d7174ddad049e2f6c029f19ff8ced97cc611，W d712972e92f5f924293ccf4dd699e929d9fd6b46。仅 VirtualReceiverManager 注入 UID、默认 ID、OutputControlIO、恢复接口及监听 IO；默认系统依赖和原异步弱捕获不变，假端主 actor 定序。新建 MirrorGenerationTests。真实 activate 后 finish 将陈旧 V 校到 P=.60/0，保持等待验证，固定两端身份。各两新初态：无变化；V 降至 .05 或静音，旧通知先到应写 P 一次，晚于第二次 finish 则怀疑 V 被写回 .60/0，P 不降；判据看实值与逐写回执，禁止覆盖。换代后独特 .03 旧回调应零写，新回调同值写 P，反证缓存吞掉。核实默认、监听、读写、解除。不证明真实 HAL 时序、首信号授权、账本或设备发现。
