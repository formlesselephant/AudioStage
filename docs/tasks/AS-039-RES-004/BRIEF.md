# AS-039-RES-004 r1 · P04 AU 生效与缺失策略接缝

Ready，须用户单项委托。按[G0 合同](../RC3_G0.md)仅 LOAD-0，生产只读、仅回传两份交接。只读 C 的 `Sources/AudioStage/App/AppController.swift`、`AU/{AUPluginManager,AUStateStore}.swift`、`Persistence/PreferencesStore.swift`、`Audio/{AudioPipelineCoordinator,RealtimeRenderEngine,RenderLifetime}.swift`，后看 `Tests/AudioStageTests/{RenderLifetimeTests,FinalOutputTests}.swift`。

- 输入：无偏好、明确 None、指定缺失、已选可用、待挂接、挂接失败。缺失保留请求，不默认绕过校准、强转 Dry 或复用其他插件；明确选 None 或原件恢复才重新允许相应 Wet，独立音量授权仍需满足。给出从选择/换设备到 required、实际 owner、渲染、存储和错误展示的判据表。
- 重点反证：P→Q→P 同项早退，第二次平滑挂接拒绝后同项无法重试，首个实例迟到相对换档的真实让出点。核实际 actor/任务边界，区分整段同步重连与先改档后排队，不能在无让出的两句之间凭空插队。热换延迟旧尾另设连续 IO 对照，不推断旧 AU 还在运行。
- 建议最小可测接缝、可复验顺序及 P03 读失败的接口需求。保留原选项、恢复、发布与失败路径，不能用直接给引擎装块代替全链。无需插件扫描、实机重现或架构重写。
