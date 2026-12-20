# AS-039-DEV-022 r1 · P02 恢复写后的真实终态

Ready，B，遵循 [G0E](../RC3_G0E_RULES.md)。W `AS-039-DEV-022-r1`，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`。FILTER=`RestoreSettlementTests`。只新建 `Tests/AudioStageTests/RestoreSettlementTests.swift`，禁改 Sources。读 C 的 Audio/RouteRecoveryStore 和 VirtualReceiverManager 的恢复调用点。预注册后仅可 git show 固定 `b2c01c0ab0dc5a416b32e1d08cbdab6b0f0e63af:Tests/AudioStageTests/IndependentClaimValidationTests.swift` 及 `5307383229bbbc3b95c3692e8779bdbce7ad30e3:Tests/AudioStageTests/LateRouteClaimTests.swift` 作参考，不运行它们。

- 重点从受理 V→P 恢复写开始，不重复仅 P→V 早删。真实 Store、显式合成账本、独立假 DefaultOutputAccess，写入、落定、读取三个事件独立编号，不能随读取次数改变落定。区分请求、受理、错误、实际选择与读值；写后成功必须有该次写后新读，不能沿用 reads.last。核 UUID、阶段、两端、重建和幂等。
- 对照同步成功、原目标消失再现；补恢复受理未确认、已生效但回读错误、重试前迟到生效、外选第三设备及受理后一直未送达的有限前缀。未确认时不虚报完成，外选不被抢回，恢复结果须有边界。不能凭模拟有限前缀宣称永久无响应或杜撰 HAL 完成屏障。若现有地址值不足以判定，列可观察事实和需要上层承担的停止接管义务。有效 Atmos 不纠正；不设计或测试本人手选 BlackHole，不将结论归因真实睡眠事件。交给后续路由任务的是判据，不是生产方案。
