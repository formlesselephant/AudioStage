# AS-039-DEV-028 r1 · P02 接收器身份与拔出事件

2026-12-20 · Ready。021 已停写，022 判据已审核；028 为唯一控制器路由段与虚拟管理器写者。用户单独转发委托并确认无其他重载后可复用已释放的 LOAD-2 B，单前台 -j 1。仅 G0 隔离验证，不修复业务。不在真实机器上执行插拔、音频、睡眠或设备操作。

## 补充合同

从 D `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev` 读 AGENTS、本人 BRIEF 和 [G0E 规则](../RC3_G0E_RULES.md)。仅对本人替代首发 ID、固定版本和槽位，其余沿用 D 身份、先登记、只读 Git、预注册、阻塞、隔离、唯一构建命令、冻结流程。D 的 F=`b2683bf03c01a64ab3cd2acb792545e7b87d0ce4`，按合同查限定范围。仅核路线图末行 G0E Open 且点名本人，禁读其他任务、历史结论或用户数据。D 仅本人 r1/STATUS.md 与 REPORT.md。

W `~/Developer/experiments/.worktrees/AudioStage/active/g0e/AS-039-DEV-028-r1`，分支 `rc3/g0e-dev-028-r1`。C=`52a04fceac9a03a97fcd689c09006e9fb61286c7`，Sources 树 `e48348edbcfec3d1147dce7babb5d9ed00b4498c`，Tests 树 `7a2608803c591136159bbc8a81652c2c144624d3`。已含 StoreValues、镜像 IO 注入和参考测试。AppController 仍为原 blob `b35805d5a160d3f18875dafa26464ca799215c76`，不导入 021 增益协议。VirtualReceiverManager 的输入 SHA-256 `d22e24e3aa3826db222549bb98759144959241d967ffec5beef4c8ca9f43baa7`。

- W 仅新建 `Tests/AudioStageTests/ReceiverIdentityAndWakeTests.swift`，FILTER=`ReceiverIdentityAndWakeTests`。只允许在 `Sources/AudioStage/Audio/VirtualReceiverManager.swift` 的外部 IO 与 `Sources/AudioStage/App/AppController.swift` 的默认变化、设备表、睡眠/唤醒路由相关局部接点作无行为变化的假依赖注入。允许读 C 的以上源文件、Audio 下 AudioSystemMonitor、OutputControls、CoreAudioHelpers、RouteRecoveryStore、RouteTransactions、SampleRateController、AudioPipelineCoordinator 及 Persistence/PreferencesStore。预注册后仅参考 C 的 MirrorGenerationTests、RouteRecoveryTests。禁止改增益、待机、AU、RT、账本或镜像算法，禁止构造真实 AppController、系统监听和默认 IO。仅用显式内存依赖；需要真实 Store 时仅用 IsolatedFixture.withDirectory 下自有合成账本和假 DefaultOutputAccess。
- 先确认从构造到析构、失败及回调均不触发真实 HAL 或服务。**第一交付**：走真实 find、prepare、activate 选择及写入判断；只有同名通道足但 UID 非可信、可信接收器、无接收器、枚举变化及 ID 复用。逐一计速率、布局、标量、mute、默认输出的尝试、受理、实际值及读回；不要让假端提前筛掉非可信对象。无相应触发机会时不得记为成功阻止。可信正控必须能正常工作。
- **第二交付**：在可达的真实路由入口用假时钟分别驱动清醒拔出、仅熄屏无 sleep 通知、系统睡眠再唤醒，再插及二拔。覆盖有效 Atmos 一直保持 V、物理端暂缺或插孔未上报、延迟枚举、冷却内外、事件重复或反序、外选第三设备。每次记录前后选择、端点可用性、监听代号、事务及应用请求/受理/落定/新读，明确谁导致哪次变化；无证据的来源记未知。不得把返回 true 或清账当作旧请求排空，不把模拟路径当成 R-13 真实根因。不考虑用户本人手选 BlackHole，不猜扬声器或自动解静音。
- 每个关键场景两份新初态。不能接到完整入口时不复制业务状态机，标出已覆盖的实际边界和最小阻塞。若需扩大源码写集或重构，先停报。只测不修。交接 029 前列出触碰段和共享依赖，冻结后不接写。末行 `FROZEN AS-039-DEV-028 r1 52a04fceac9a03a97fcd689c09006e9fb61286c7`。
