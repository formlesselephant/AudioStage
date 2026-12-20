# AS-039-RES-025 r1 · P06 AU pull 合同边界

Ready，LOAD-0，无 W、无计算窗口。遵循 [G0E](../RC3_G0E_RULES.md)，C `063e22daaff423bde47648aa4f9fa47ea3e24598`。仅本人 r1 交接可写。允许 `xcrun --sdk macosx --show-sdk-path` 与 `--show-sdk-version`，在该本机 SDK 内仅查 AudioToolbox、AudioUnit、CoreAudioTypes、CoreAudio 的公开头及公开模块接口，禁私有接口、网查、编译、插件、运行或访问用户资料。

- 先按公共声明独立列有依据的规则与未规定项，记 SDK 版本、相对文件与行号、短引文，区分 E1、E2。再对照固定 C 的 `Sources/AudioStage/Audio/RealtimeRenderEngine.swift` 中 setupPullInputBlock 及其调用、AUOutputSafety.swift、AU/AUPluginManager.swift 与 `733ffca97d3a409c3c6dac95a02588f21679aa75:Tests/AudioStageTests/AUPullWindowTests.swift`。只读固定对象，不看其他任务报告。
- 给等长、T/T+offset、有效/无效 sampleTime、分拉、重拉、超出当前窗、缓冲容量、借址或拷贝、错误响应及指针有效期矩阵。区分公开保证、插件责任、当前宿主支持范围、即使请求异常也不能暴露旧数据的防御要求。对 512→128 请求 256 和两个 64 的证据逐条定性，给最小合规处理与反证。未规定就写未知，不声称真实第三方违规或堆越界。不做动态复现。
