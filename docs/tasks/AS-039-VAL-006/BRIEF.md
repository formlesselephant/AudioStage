# AS-039-VAL-006 / r1 · Match 与 Guard 增益归属

**Ready，未委托。** [共同规则](../VALIDATION_RULES.md)与[执行合同](../VAL_EXECUTION.md)均必读。A 槽，`R=/private/tmp/AS-039-VAL-006-r1-44316a7`，G=`match`、`guard`。原 V2 场景 4–5。全内存，state 无业务 IO。

- 可导出 GRAPH、`App/AppController`、`Persistence/PreferencesStore`、`Audio/BRIRLibrary`（仅值类型）。测试参考 `FinalOutputTests.swift`、`RouteVolumeIntegrationTests.swift`。仅内存 defaults、假设备与插件身份、可控虚拟时钟和事件队列。保留增益选择、档案持久化、测量开始/结束/取消、判票、统计发布与 Guard 取值判断。记录每个请求时刻的 UID、窗口、手调、实际增益、偏好和档案写入，既查中间写也查终值。
- `match`：A 已有 Wet−Dry −6 dB、原始 Wet 峰 −20 dBFS，切 B 0 dB 待首信号，B 不送信号，虚拟 3499/3500 ms 分界。过期结果对 B 三处变化和写次数均 0；同设备有效窗口 0→+6 dB 作正对照，另核峰值约束。分别插入手调、旁路、变频、AU 故障、Guard、连续重启和旧任务取消晚到。分开验证原切档调用链和注入统计下游。再以 96k/512 两组可辨非零双耳 PCM，原累积路径在第一字段写后暂停，结束/失效/重启后放回，核三字段仅同一有效窗口完整组合或拒绝。对照完整块前后、旧请求无写。直接注入不能证明并发可达。
- `guard`：同档 +4 dB、excess 1.7 dB 对照目标 +2.5 dB；另核零、负、禁用、旁路、失效、同一事件重复消费。延迟投递到用户改值、切档、重启前后，旧事件不得误减新意图、错写或回升。区分原触发、原消费及注入事件；用合成 Wet 触发时核实际条件及冷却，不以假通知证明上游触发。未定持久化策略留 D4，不改变增益上限或执行真机增益试验。
