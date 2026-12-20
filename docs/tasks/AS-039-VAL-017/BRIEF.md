# AS-039-VAL-017 r1 · P02 所有权与恢复能力独立验证

Ready，须单项委托。[G0D 合同](../RC3_G0D_RULES.md) · W `AudioStage-g0d-val-017` · D 槽 · SUITE=`IndependentClaimValidationTests`。唯一新测试在 W 的 Tests/AudioStageTests。禁止改任何原件，无权读取其他报告。第一步只看 C 的 `Sources/AudioStage/Audio/RouteRecoveryStore.swift` 与 VirtualReceiverManager 的恢复调用点以及合同允许的夹具。先把独立模型、不可区分输入、判定和正反对照写入本人 STATUS，再读 C 的 `Tests/AudioStageTests/LateRouteClaimTests.swift` 和相对 `9ad70096f51a8edabf06d07e3de7e7f10b29bd45` 该文件增量，不读提交说明。不得运行被审套件。

- 自建有序假 DefaultOutputAccess，显式 URL 和合成 JSON。在受理、外部落定、回读、恢复、重建之间选择独立于读取次数的顺序。覆盖正常、原端点暂失后返回、明确放权与第三方选择。记录阶段、有效身份、实际输出、请求、接受、错误、最终可恢复性和幂等性。每个关键目标两份独立初态，不用真实时间、用户设备或真实默认值。
- 逐一挑战被审断言能否识别：虚假完成、持有无效记录、额外读一次、无限未决、覆盖明确外选。独立真实调用、测试替身构造的负控及对旧断言的静态反例分列 E3/E2。若某错误无法从现有接口判定，列最小补证；不把模拟结果归给用户现场。输出必修、补证、可接受及反证，不做修复。