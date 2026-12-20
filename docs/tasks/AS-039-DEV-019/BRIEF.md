# AS-039-DEV-019 r1 · P05 测量发布一致性

Ready，须单项委托。[G0D 合同](../RC3_G0D_RULES.md) · W `AudioStage-g0d-dev-019` · C · SUITE=`MatchPublicationTests`。仅可改 `Sources/AudioStage/Audio/RealtimeRenderEngine.swift` 中原 Match 测量发布接缝。可读 Audio 下 RenderEvents、RenderLifetime、AudioPipelineCoordinator、TapInputLayout 及 App/AppController 增益入口，预注册后可看 Tests/AudioStageTests/FinalOutputTests、RouteVolumeIntegrationTests 对应 Swift。不得改 Guard、AppController、测量公式或原子顺序。

- 允许把原三字段逐项发布操作改为同文件内部可内联的具体方法，由 RT 和隔离测试共用相同写原语，保留原有顺序、精度、.relaxed 等语义，不改读取和旧票行为。不能公开裸原子、用额外 RT 回调、标志、阻塞、锁、日志、堆分配、动态派发或编译器条件制造交错。若原等价性无法给出，先停审。保留实际 begin/finish/cancel；明确离线分步和真实 processIO 路径各自证明什么。
- 先独算两组完整有效三元组及不同的增益/限峰结果。对每份新引擎先给完整 A，再按实际字段顺序给 B 的 0、1、2、3 项，分别结束。无新写且同窗 A 仍有效、完整 B、空窗、重复消费及显式取消为对照；中间只能拒绝或读到完整有效组，不可混用。另测旧回调读取 active 之后取消并启动新窗，再迟到发布。复验至少两轮，核实际调用及数据、非有限和新窗正常结果。手工顺序不能证明全部真实交错、内存序或宿主写入。
- 仅锁定现状，不引入新版本协议。回传所需最小宿主契约，不得查看 020。