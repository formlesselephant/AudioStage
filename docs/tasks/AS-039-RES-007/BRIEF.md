# AS-039-RES-007 r1 · P07 房间切换的最后有效请求

Ready，须用户单项委托。按[G0 合同](../RC3_G0.md)仅 LOAD-0，生产只读、仅回传本人两份交接。只读 C 的 `Sources/AudioStage/App/AppController.swift`、`Audio/{AudioPipelineCoordinator,RealtimeRenderEngine,RenderLifetime,BRIRLibrary,MIMOConvolverEngine}.swift`、`Persistence/PreferencesStore.swift`，后看 `Tests/AudioStageTests/{RenderLifetimeTests,EnduranceTests,PartitionTimelineTests}.swift`。

- 独立列出 A→B→A 在准备、发布、淡化、提交、退役和换代各时点的请求键、当前与待提交实例及最终偏好。区分同代已发布者必须安全收尾、取消过时准备、延迟退役和用户最终请求。不能为达成表面一致提前释放读者持有对象。
- 双链 Auto Level 修改中单独改 Music 或 Atmos 尾长，分别设计有序和交错对照；同键独立历史、缺文件、构造 nil、抛错和重连分开。用实际生效键而非显示名判定；给最小确定性屏障、到达与释放回执、失败退出和修改责任。指出可以避免重复构建的边界，禁止无实测推断功耗。
- 输出回归用例矩阵和最小改动选项，说明和 P04 共享串行化、P06 房间拒绝的冲突点。禁改代码或创建探针。
