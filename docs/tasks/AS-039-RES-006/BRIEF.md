# AS-039-RES-006 r1 · P06 IR 有效性与声音判据

Ready，须用户单项委托。按[G0 合同](../RC3_G0.md)仅 LOAD-0，生产只读、仅回传本人两份交接。只读 C 的 `Sources/AudioStage/Audio/{BRIRLibrary,MIMOConvolverEngine,RealtimeRenderEngine,PartitionSchedule,Discrete71HRTFEngine}.swift`、`Persistence/PreferencesStore.swift`，后看 `Tests/AudioStageTests/{BRIRBoundaryTests,BypassHistoryTests,PartitionTimelineTests,FinalOutputTests}.swift`。禁真实 IR、插件、设备、外部检索。

- 按 4/7/14/22 通道分别追实际映射、模式、必需输入、仅单耳有能量、可选环绕对与 LFE 派生。给每类完整正对照和关键路双耳全零反例。目标是拒绝不完整的必需路径且不误拒合法低通道或稀疏格式；说明应在哪一层判断，何时才可保留兼容旧图。不能以通道数或 active 标记代替最终双耳证据。
- 独立设计同源 48k 8192 对 16×512 的掩码/逐样本参考和 96k/512 快捷路径旧标记验证。提出在上层拒绝异常房间后仍能覆盖底层缺陷的最小入口，分清整链旁路、延迟冻结和卷积尾。检查不增加稳态 RT 分配或改变正式调音的实现边界。
- 对 AU 分拉、超当前块借址和拷贝仅列内部可证行为、有效时间戳与容量假设，未证的第三方合同标未知，留后续独立核实。不要按猜测决定 API 合同。
