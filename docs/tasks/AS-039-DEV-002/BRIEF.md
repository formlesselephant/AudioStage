# AS-039-DEV-002 r1 · P02 迟到接管账本

Ready，另需用户委托。[G0 合同](../RC3_G0.md)为必读。W 为 D 同级 `AudioStage-g0-002`，分支 `rc3/g0-002`。LOAD-1→获准 LOAD-2 B。唯一交付 `Tests/AudioStageTests/LateRouteClaimTests.swift`，SUITE=`LateRouteClaimTests`。只读 C 的 `Sources/AudioStage/Audio/{RouteRecoveryStore,VirtualReceiverManager}.swift`、`Package.swift`、`Tests/AudioStageTests/RouteRecoveryTests.swift`。

- 显式传假 DefaultOutputAccess 和临时账本 URL，禁默认构造。测试唯一业务 IO 是当前进程临时目录中的独占 UUID 子目录及合成 JSON；先核临时根属于 B/tmp，测试源码须可移植，可通过测试环境变量 TMPDIR 和规范化真实路径核对，不硬编码本机路径。只收尾自己已验证创建的文件与空子目录，拒绝链接；记录删除前的 JSON 状态。
- P→V 写已受理，current 前两次仍返 P，第二次取值后生效 V。调用原 activate、失败后的 restore 和新 store 再 restore。证明写已受理且旧读到达；不能返回已恢复且凭据丢失、默认却为 V。不得要求无条件写回；未解决时应保留可核验凭据，明确第三方选择绝不抢回。断言语义不依赖修后必须读取固定次数。
- 正反对照：同步切换及恢复、第三设备接替、仅 preparing、原目标不可达后重现、无账本手选 V。写序列、回读、文件存在性与重建均核。不要声称已解释 R-13 或所有系统时序；禁止实际设备、偏好与配置。只交失败回归。
