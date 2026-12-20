# AS-039-VAL-018 r1 · P03 档案与迁移独立验证

Ready，须单项委托。[G0D 合同](../RC3_G0D_RULES.md) · W `AudioStage-g0d-val-018` · SUITE=`IndependentStoreValidationTests`。**先 LOAD-0/1，准备测试后在同一会话等用户明确分配已释放的 A/B/C/D 之一；获批前禁编译。** 只新建本人测试文件。优先读固定 C 下 Sources/AudioStage 的 AU/AUStateStore、Persistence/PreferencesStore 及合同点名夹具。先在本人 STATUS 记录独立预期、恢复不变量、反例、触发和局限，再看 `Tests/AudioStageTests/ProfilePreservationTests.swift` 与相对 `9ad70096f51a8edabf06d07e3de7e7f10b29bd45` 的该文件差异，不读提交说明。不跑已有测试，不看原日志与报告。

- 显式内存 StoreValues 和合成测试根，禁止 .standard、suite、真实配置或插件。用独立字段、读取和写入轨迹区分可恢复副本、迁移归属、失败拒写、成功落盘与再次载入。正常写及后续更新、损坏邻档与新增、旧值迁移、读错与缺失分列；不能安全模拟暂读错就标未覆盖，不改权限或篡改外部路径。每个关键目标两份初态，核原始成员、目标结果和重建，不以单一 getter 自证。
- 检查被审断言对全部拒写、假成功、字节变化但保全、丢失未知字段、串档是否会误报或漏报。可用内存替身故意拒收某次写作单列负控，不改原程序、已有测试、存储接缝和目录校验。真实方法实测、人工故障、原断言静态分析分列；不得把结构错误称为瞬时 IO。完成动态验证并释放后才冻结。若窗口未授，只在状态及对话报告待窗，不自动轮询或抢占。