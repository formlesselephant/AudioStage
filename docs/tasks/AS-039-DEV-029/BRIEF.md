# AS-039-DEV-029 r2 · P04 · AU 请求与失败恢复

2026-12-26 +08:00 · AS-LEAD-01。用户明确恢复 G0E、批准新单前台窗口，仅完成 G0。目标：最后指定的插件是否真的在处理当前设备的声音？只在隔离树取证，不修业务。主会话非作者核验、裁决，执行者不再委派、不提交 Git、不自行验收。

## 后继委托与入口

- 旧 r1 本页保存在 D `504de9b9e1122b8f5531486fdbdf52a7f796a81b`，blob `1f6ee861b4c2712fb68f72e07e9a7cb467ac0005`，旧轮按签发时 `c2f1ab3` 的规则核稿。未见登记，历史发出与否未知。用户确认旧会话均已停，旧令作废。主会话核 r1 树干净、无构建目录或打开句柄，保留原位，不读不复用。023 暂读边界和 028 停写交接已核；只承接问题和固定输入，无 r1 成果、旧窗口或写权继承。r2 从头验证。
- D `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev`，`development/v3.9.0`。仅主会话给本人的直接委托生效。必读 D 的 `AGENTS.md`、本页和 `docs/standards/ENGINEERING_SOP.md`、`docs/standards/ai-sop/{COLLABORATION_SOP,REVIEW_SOP,RESOURCE_POLICY}.md` 全文，适用 v4.3.0 和本轮更严约束。首条给出 D 签发提交 F、入口 blob 与获准摘录。核 D 物理根、分支、HEAD=F、上述五份规则与任务书在 F、索引、工作区一致。核 `504de9b9e1122b8f5531486fdbdf52a7f796a81b` 至 F、索引、工作区的 Sources、Tests、Scripts、Tools、Resources、Package.swift 无差异，仅核差异名。只列本人 D 任务目录直接条目及核本人父链。禁读其他任务、控制台、用户委托页、决策、路线图原件、历史裁决、归档、个人偏好、实际安装、其他树与私人数据。不要跟随规范链接扩读。W 内旧入口不生效。
- W `~/Developer/experiments/.worktrees/AudioStage/active/g0e/AS-039-DEV-029-r2`，分支 `rc3/g0e-dev-029-r2`，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`。核 D/W 共库、W 顶层、父链真实无链接、本人所有、W 0700，分支、HEAD、工作区含未跟踪及忽略项干净，无 `.build`、`.swiftpm`、同名链接或既有过滤命中。核 Sources 树 `76fa75bf7edd29ffeae30fe187e3f29f21f66898`、Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`、`Resources/Info.plist` blob `d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`、`Package.swift` blob `c397e6445211c9cf98cd85ffb08976360519f0c7`。核 SHA-256：`AppController.swift` `be8e8b8833130f00b6493930746a7058a967827f3913a876545dacd00cd7f597`，`AUPluginManager.swift` `6faea803a3271738b47cae5da1d493a8d94d1dbb3c1757638ca1b68736438a61`，`IsolatedFixture.swift` `fb9670fb34f94fb1d6121d61ec080c6347116ea04e4149f40bd77a0efc5a845c`。C 比生产多既有存储隔离接点与夹具，非修复基线。
- 仅准本地只读 Git（`GIT_OPTIONAL_LOCKS=0`，禁外部 diff）、文件与元数据核验、工具存在性、SDK/版本查询、校验值和下述点名读写与计算。仅核本机 Swift、SDK、Testing 插件存在、W 清单无外部依赖。不得探查进程、其他项目或真实服务。网络、下载、安装、启动退出应用、真实设备或 AU、切路由、放音、音量、用户配置、素材、defaults 含 suite、后台、清理、Git 写操作均禁止。工具在 D `.pi/` 自动留存已知；不自行访问。若项目根外操作触发审批，只请求本任务 W 和指定工具核验，不申请整类放行。

## 领取与隔离

常规文件回传。先完成上述可重复只读检查，核 D `docs/tasks/AS-039-DEV-029` 及父链真实受控、本人所有，`umask 077` 排他 `mkdir r2`（不用 -p），确认本人 0700，D 仅可写 `r2/STATUS.md`、`r2/REPORT.md`。首次创建失败、错库、身份、权限、路径、重领或准入不清：零后续写入，对话告警停。核持有权后 STATUS 记 Running、F/C、核验、本人和时间、独立预期、正反控及推翻条件，先登记再读参考测试。首个实际结果经插件简报主会话；不等转话。LOAD-1 准备，不在 D 构建。

- W 只新增 `Tests/AudioStageTests/AURequestRecoveryTests.swift`；仅可在 `Sources/AudioStage/App/AppController.swift` 的 AU 档案应用、选择、加载、同步局部判定及 `Sources/AudioStage/AU/AUPluginManager.swift` 的外部插件、存储和观察端口作最小等价注入。优先把真实判定提取为原入口和测试共用的局部函数。保持默认实现、异步边界、弱引用、错误和提交次序。不复制理想状态机，不改路由、时钟、增益、待机、存储、协调器或 RT，不新增 unchecked、RT 探针、锁、分配或日志。需大改或扩大写集停报。
- 按需读 W 的 `Sources/AudioStage/` 中涉及 AU、档案、路由排队、协调器、门、渲染及生命周期的源文件，清单与 `Tests/AudioStageTests/IsolatedFixture.swift`；预登记后可读同目录 `BypassHistoryTests.swift`、`RenderLifetimeTests.swift`、`FinalOutputTests.swift`。其他测试限过滤同名检查与发现副作用静态核验。发现、默认参数、init、失败、析构均须先核。禁止实例化 AppController、真实 AU/组件、HAL、默认管理器、注册监听、启动普通协调器的 wet reset 事件线程。只用显式内存端口、合成参数和离线渲染。任务与 continuation 全部归还、等待退出。不能只凭 HOME 隔离。
- `IsolatedFixture.withDirectory` 仅限同步作用域内自有合成文件，不让任务或 URL 逃逸。异步用内存存储，分列与原存储的证据边界。暂读错误不是无偏好，不改写原件，不用 Void 证明拒写；正式 P03 联调另做。

## 判据与取证

每个关键场景两份独立新初态。先核正常对照与可判错的反控；不强行造红。按优先级做可达部分，标出未触达和最小缺口。

1. 比较从无实例及已有 A/P 进入 B 的指定缺失、无偏好、明确 None、正常 Q。区分原始请求、全局和设备选择、实例、挂接、可见错误、保存前后及重建。不能把无插件时碰巧相等的输出当成 Q，不允许其他档案的 Wet 冒充目标。
2. P→Q→P、第一次摘块与第二次挂接分别拒绝后重选。记录任务取消、挂接次数、实际 owner、可见失败和恢复。真实控制器调用点可用可控假挂接端拒绝，不证明生产 gate 拒绝的可达性。切率排队用真实 `RouteTransactions` 让出点与同步先完成对照，不凭空加调度点，不用 sleep 猜时序。
3. 优先把同一假端的实际提交接到真实离线 `RealtimeRenderEngine.setAURenderBlock` 与 `processIO`，分别标记 owner 与实际执行块，不用预期 ID 驱动输出。96 kHz、512 帧，输入 .25，A/P、B/P、A/Q 稳态 .125/.0625/.25，逐块两耳误差 <1e−5，None 另核零 AU 调用。区分旧历史与旧 owner 新调用。仅门关闭且排空时配置，退出同样回收。未真正连接的分段结果不称端到端。

## 新窗口 R2-AU · 单前台 LOAD-2

用户已确认无重计算或独占测量，批准只供本轮的新窗口，主会话协调。执行前在 STATUS 记安全核对、默认等价性、过滤范围与窗状态；若冲突、中断、信息失效或资源异常停报。只在 W，`umask 077` 排他创建 `.build` 再建 `.build/g0e`，其下 home、tmp、cache、config、security、scratch、modules、evidence 八个独立目录，逐一核实无链接、实际路径、所有权及 0700。仅以下命令，N 从 1 起，日志排他新建，记录退出码。禁全套、其他过滤和其他构建。仅本人测试或接点编译/夹具错误可在写集内纠正并另号再跑；产品红测不修，超时、隔离失败、过滤错误或需扩权立即停报。

```sh
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
FILTER=AURequestRecoveryTests
N=1
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

## 冻结与停止

- 发现阻塞或危险先停，立即经插件报 AS-LEAD-01：ID、轮次、影响、断点、实际写集、占用、解除条件。仍有交接权才在 STATUS 记 Blocked，失权只对话。主会话负责收讫、协调及决定是否另开后继轮；不得擅自翻轮或自动恢复。
- 核实际命中、W `git diff --check HEAD`、含未跟踪的状态、变更与新增文件和所有日志 SHA-256。REPORT 写明 ID、F/C、实际命令、分母、首错、正反控、实际副作用、误差、偏差、未测、证据相对位置与回退。区分 E2 静态、E3 合成、编译或夹具失败、产品反例；保留 W、缓存和日志。报告复读后末行 `FROZEN AS-039-DEV-029 r2 d712972e92f5f924293ccf4dd699e929d9fd6b46`。最后在 STATUS 写报告 SHA-256、Submitted、前台退出、无后台、释放 R2-AU 与停写；再对话交付即停。主会话核冻结和原件后另写 REVIEW，不合入取证改动、不回收树。
