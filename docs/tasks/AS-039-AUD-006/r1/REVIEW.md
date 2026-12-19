# AS-039-AUD-006 / r1 · 测试可信度

**Accepted · 静态成果。** AS-LEAD-01，2026-12-19。参与过原实现，非独立实测。[任务书](../BRIEF.md) · [状态](STATUS.md) · [冻结报告](REPORT.md) · [汇合与后续](../../../plans/post-v3.8.0/rc2-review.md)

RC 2 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，SHA-256 `06bddf0345ba261809db374ee26937f9da7ecdb6661bf0e6e33f3b621ebbf5e9`。真实目录、ID、轮次、Submitted、末行和摘要一致。授权只读与本人两份交接；审时 HEAD `f3147cf` 限定树无差异，未见越权改动，执行者报 LOAD-0 已释放。E2，动态样本 0。

验收：不变量到断言的映射、可漏反例、有效局部证据与建议阈值齐全。F01 是工具缺陷，F02–06 是证据不足，不能据此认定对应生产故障已发生。原 V1–3 是报告内分组，不是正式委托编号。

| 原号及现评 | 回查与反证 | 最小补证 |
|---|---|---|
| AUD-006-F01 P0 | build-candidate-brirs.py:434–463 验证失败仍可 unlink；brir-staging.py:11–49 另测生产脚本 | VAL-004 静态拒绝危险入口；将来注入临时根再核零覆盖 |
| AUD-006-F02 P1 | RT:946–965,1466–1478 有复检；RouteVolumeIntegrationTests 不保证块中撤权，FinalOutputTests:337 起跳过故障中间输出 | VAL-001 在两检间设票；VAL-003 逐块双耳核下坡与延迟 |
| AUD-006-F03 P1 | RenderLifetimeTests:58–115 测试自持 unit，不能单证独立 owner。259–280 的 RenderSlot 退役另有强断言 | VAL-003 块不捕获 owner，排空前析构 0，解绑后 1 |
| AUD-006-F04 P1 | SafetyTests:323–350 直接装块，档案往返和参数复位不能串证管理器到声音 | VAL-002 双 UID、插件、持久化与实际双耳特征 |
| AUD-006-F05 P2 | RenderLifetimeTests:179–192 睡 12 ms 不证明捕获旧 revision；非空不能识别块 | VAL-003 可控屏障和新块独有输出 |
| AUD-006-F06 P2 | PartitionTimelineTests:47–58 用生产 d，另有硬编码表；EnduranceTests:120–138 恒值左尾不足以查右路中段 | VAL-003 独立余数和非周期全块参考 |

未覆盖真实调度、插件、发布物或硬件。任何未到屏障的场景不得报通过。无集成或回退动作。
