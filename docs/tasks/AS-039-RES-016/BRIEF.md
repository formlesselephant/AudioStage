# AS-039-RES-016 r1 · 测试隔离与存储注入独立复核

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-0，**仅在 D 读固定 Git 对象，除本人状态与报告外不写，禁编译运行**。不访问独立工作树、日志、旧报告及方案。最初先读 C 的 Sources/AudioStage/{Persistence/PreferencesStore,AU/AUStateStore}.swift 和 Package.swift，写明不变性与反例，再只读以下对象差异及所列文件，不读提交消息：

- `4cb1a1b`→C：Tests/AudioStageTests/IsolatedFixture.swift。
- C→`d712972e92f5f924293ccf4dd699e929d9fd6b46`：上述两存储；其后→`392499dc2cf039912a595b54871a1ec148cb6feb`：Tests/AudioStageTests/ProfilePreservationTests.swift。
- C→`c4e2436188dc79be1c4808b54562a15b9f43b2d7`：Tests/AudioStageTests/LateRouteClaimTests.swift。

复核每段父子、增量路径和身份。判断注入前后初始化、actor 隔离、UserDefaults 重载、写入及异常处理是否可能改变被测行为。检查临时根含正常 SwiftPM 与显式 TMPDIR 两条路径、链接、错误清理和普通文件阻挡，区分受控测试环境前提与未防护情况。逐条审测试是否会因断言同源、错误分支、非目标 IO 故障误报，哪些期望过度指定修复或漏掉新档覆盖。报告按必须修、集成前补、可接受及反证分类。禁止验证真实数据、构造危险链接或实机复现。只评设计，不猜测运行结果或自批合入。
