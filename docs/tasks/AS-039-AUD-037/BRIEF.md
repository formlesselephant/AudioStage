# AS-039-AUD-037 r1 · G1 路由与首次静音复核

AS-LEAD-01 委托一位非作者。用户「同意，开始吧，记得要并行操作提高效率啊，上限8个子会话」。只修严重主链问题，不扩查排列。应用接管有证据且原端可安全恢复才自动恢复；未知不抢写、不猜外放，尊重用户另选。本人不手选 BlackHole；用户另定只接管标准 16ch，接收器管理器及宿主后续单独接入。首次静音应落实，不能未授权提高音量或解静音。

LOAD-0 严格只读，仅对话冻结。D `development/v3.9-dev`，基线 `df3b0f1c2895e60c702f42e94b25379a6882acf2`，仅准 AGENTS、本页、指定开发树工作区六文件及其基线版本。只读 Git 用 GIT_OPTIONAL_LOCKS=0、禁外部 diff。禁止其他材料、其他树、写入、构建、运行测试、设备、应用、音频、联网和再委派。首步按派发核验；不符停报。先由目标独立列失败判据，再读实际版本与断言。不要读作者或历史报告。

受审 SHA-256 前 16 位，分别在 Sources/AudioStage/Audio 与 Tests/AudioStageTests：RouteRecoveryStore.swift ef86ac971446a317、OutputControls.swift b11c7110b9cc749e、RouteRecoveryTests.swift 36a099d3bda4154a、RouteLeaseTests.swift 1ae2288360e5d9f9、FirstMirrorMuteTests.swift 235747cdebb0ea47、IsolatedFixture.swift fb9670fb34f94fb1。

请判断修改是否放宽旧成功/失败条件，能否识别丢账、重复写、错误恢复和静音漏写；审实际实现及可达的重大遗漏，区分本层问题和待调用者接入边界。只报影响合入的最小修正、正反证、未覆盖与结论，风险立即告警。末行 `FROZEN AS-039-AUD-037 r1 ef86ac971446a317`。主会话核回执摘要，不写报告文件。