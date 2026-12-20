# AS-039-DEV-029 r1 · P04 · AU 请求与失败恢复

**目标：用户最后指定的插件，是否真的在处理当前设备的声音？** 只做 G0 隔离验证，不修业务、不操作真实 AU 或设备。准备就绪不等于领取。AS-LEAD-01 审核；不得再委派。

## 先核身份，再领取

D `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev`，`development/v3.9.0`。仅本人单次指名委托有效。按用户转发的独立依据先核 D 及本人身份、版本和首步权限。使用 `git --no-optional-locks`，限 [G0E 规则](../RC3_G0E_RULES.md)的只读命令及首步元数据检查。只读 D 的 AGENTS、本页、该规则、[工程 SOP](../../standards/ENGINEERING_SOP.md)、[本地协作约定](../../standards/PROJECT_PLAYBOOK.md#协作约定)、规则点名的三份通用规范及路线图末行。检验委托给出的 F 在 D 可读，AGENTS、规则及上述规范须与 F 的 Git 对象、索引和工作区相同；本页须匹配用户转发的 Git blob 且无本地差异。路线图仅按规则查最后表格行，须 G0E Open 且点名本人。禁止读控制台、看板、历史裁决、其他任务、其他树、安装与用户资料。

- 本人采用本地新版两步准入，沿用 G0E 规则中的隔离、核验、唯一构建命令、收尾；本页取代原首发 ID 表、F、领取及恢复条款。旧指令不能重领。首次核验不清、重领、严格只读或路径异常：零写入，对话报告 ID、未领取、原因、解除条件与资源。
- 先按共同规则核 D、父链、所有权与回传权。只允许 `umask 077` 后在 `docs/tasks/AS-039-DEV-029/` 排他创建 `r1`，核 0700、本人与真实目录。先写 `STATUS.md`：ID/轮次、时点、准入中、未占窗。D 另仅写同目录 `REPORT.md`。技术检查失败只记阻塞编号、影响、断点、已有动作、占用与解除条件并立即对话回报；写权不明只在对话报告。正式 Blocked 后停，不自行续跑或翻轮。
- D 固定 F 取首条委托。核六项差异、W 身份与技术条件后才记 Running。预注册独立预期、反证和安全边界，再读参考测试。获准后仅 LOAD-1 准备，单前台 LOAD-2 A 还需用户明确确认窗口未被复用、无其他重载。未获窗口不编译；不轮询、不探查其他进程。若收到冲突或暂停，先停报。

## 隔离树与写集

W `~/Developer/experiments/.worktrees/AudioStage/active/g0e/AS-039-DEV-029-r1` · 分支 `rc3/g0e-dev-029-r1`。C `d712972e92f5f924293ccf4dd699e929d9fd6b46`，Sources `76fa75bf7edd29ffeae30fe187e3f29f21f66898`，Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`。模板与 IsolatedFixture 摘要按 G0E 规则；另核 `AppController.swift` SHA-256 `be8e8b8833130f00b6493930746a7058a967827f3913a876545dacd00cd7f597`、`AUPluginManager.swift` SHA-256 `6faea803a3271738b47cae5da1d493a8d94d1dbb3c1757638ca1b68736438a61`。

- 仅新增 `Tests/AudioStageTests/AURequestRecoveryTests.swift`，FILTER=`AURequestRecoveryTests`。W 仅允许 `Sources/AudioStage/App/AppController.swift` 的 AU 档案应用、选择、加载、同步局部判定及 `Sources/AudioStage/AU/AUPluginManager.swift` 的外部插件、存储和观察端口作最小等价注入。优先把真实判定提取为原入口和测试共用的局部函数。不得新造平行状态机、修改路由、时钟、增益、待机、存储、协调器或 RT；不复用其他任务的改动。需要大幅改造或扩大写集则停报。
- 另可读 C 下 `Sources/AudioStage/` 的 AU、Persistence、Audio 中直接涉及档案、路由排队、协调器、门、渲染和生命周期的源码；按规则读清单、模板、夹具。预注册后参考 C 下 `BypassHistoryTests.swift`、`RenderLifetimeTests.swift`、`FinalOutputTests.swift`。不查旧报告或归档。发现、默认参数、init、失败、析构均须先核，禁止实例化 AppController、真实 AU/组件、HAL、默认管理器或注册监听。普通协调器初始化会安装 wet reset 事件线程，不可直接用。只可显式内存端口、合成参数及离线渲染，禁止后台线程、外部进程、真实服务。可控任务与 continuation 必须全部归还和等待退出。
- `IsolatedFixture.withDirectory` 仅限同步作用域内使用自有合成文件，不让任务或 URL 逃逸。异步流程用内存存储端口，分列与原存储的证据边界。暂时读错不等于无偏好，不改写原件；正式 P03 结果联调另做。

## 判据与交付

每个关键场景两份新初态。先核正常对照和能判错的反控。按优先级做可达部分：

1. 比较从无实例及已有 A/P 进入 B 的指定缺失、无偏好、明确 None、正常 Q。区分原始请求、全局与设备选择、实例、挂接、错误、保存前后及重建。不把无插件时碰巧相等的输出当正确 Q，不允许其他档案的 Wet 冒充目标。
2. P→Q→P、第一次摘块与第二次挂接分别拒绝后重选。记录任务取消、挂接次数、实际 owner、可见失败和恢复。真实控制器调用点可用显式可控假挂接端返回失败，标明不证明生产 gate 拒绝的可达性。切率排队用真实 `RouteTransactions` 的让出点与同步先完成对照，禁止在同步入口中间凭空插入调度点或靠 sleep 猜时序。
3. 优先让同一假端的提交接到真实离线 `RealtimeRenderEngine.setAURenderBlock` 与 `processIO`，假 owner 与实际执行块分别标记；不要用“应该提交”的 ID 驱动输出。96 kHz、512 帧，输入 .25，A/P、B/P、A/Q 稳态 .125/.0625/.25，逐块两耳误差 <1e−5，None 另核零 AU 调用。区分首段旧历史与旧 owner 新调用。不在 RT 增加探针、锁或分配。仅在门关闭并排空时配置，退出同样回收。

没有真实连接的分段结果不能声称端到端；明确未达到的入口、最小接点和未测项，勿靠重复已有推导补数。先在 STATUS 记默认等价性和隔离检查；编译只用规则指定命令，限本人夹具或接点错误按原约另号重跑。完成后核实际写集、全部日志与摘要，记录相对证据位置和资源释放。最后行 `FROZEN AS-039-DEV-029 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46`。按约提交即停，等主会话审核。
