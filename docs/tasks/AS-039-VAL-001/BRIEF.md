# AS-039-VAL-001 / r1 · 音量、静音与路由

**已关闭 · [r1 Accepted](r1/REVIEW.md)，不得重新领取。以下是历史执行合同。** VAL，LOAD-2。[共同边界](../VALIDATION_RULES.md)是本任务书的一部分。须同时满足路线图末行准入、用户在独立新会话中明确委托本项 r1、隔离与资源核验。没有委托不建目录、不导出、不构建。独立验证宿主决策，不能证明真实 SPL 或系统静音位置。

首次启动没有创建 r1 或隔离根，未运行，原 LOAD-2 窗口已释放。重新读取[共同规则](../VALIDATION_RULES.md)与路线图末行：固定对象 `Resources/Info.plist` 预期 3.8.0/1；交付件 3.9.0/390.0.9 不参与源码版本相等比较。只在用户重新委托并确认窗口、两处路径仍不存在时首次领取 r1。不得沿用旧窗口或自动重试。

## 入口与记录

固定 RC 2：AppController 的首检、确认、允许与待机调度；PreferencesStore 的连接票；OutputControls/VolumeMirror、VirtualReceiverManager、RouteRecoveryStore、Coordinator、Tap 与 RenderEngine。仅注入假时钟、假双端 HAL、进程活动、Tap/默认输出事件记录器及纯内存回调；不得初始化真实控制器依赖。按单调事件序号记录 UID 代号、会话/代次、读写、实际回读、Tap 生灭、授权、恢复凭据和左右 PCM。不能接通真实宿主逻辑则分层报告缺口。

## 待证与对照

1. 固定 DAC 三次读失败，拒绝、关闭及未决定各跨待机 30 秒至下一次活动通知前。已捕获且应静音的目标不得出现无保护间隙；应用零样本不替代 Tap 在场。另列冷启动未建 Tap、主动停用和已授权正常待机。
2. 已播种 0.60，首信号后虚拟先降至 0.05 或静音，延迟通知跨监听换代；对照通知先到。不得覆盖降幅、解除静音或在未确认时自动放行。另测同 UID 重连、旧 ID 复用、缺属性、量化和左右部分失败；逐路只降不升，超限请求 ≤0.66 且实际下降，最高回读 0.68，仅已核验同一量化步可复用。
3. **不预先 seed**：无标量但独立静音可读写，明确允许本连接，虚拟首次 0→1 后重复通知。核物理静音确已写入并回读，缓存不算成功；对照已播种、无静音能力及写失败。不得为修补情形测试而自动授权提高音量。
4. 同名 16×16 非可信实体与可信接收器对照；前者布局、速率、音量、静音和默认写入均 0。默认变更延至两次旧值回读后，另测 preparing 中断、用户改选第三设备、停图失败、退出及重启：不抢回用户选择，状态可诊断，不能误报恢复。区分接管错误和插件错误；不推断实际 AirPlay 原因。
5. 96k/512 稳定非零双耳，在入检后、末检前设新票，放开受控假块。该块及后续待授权块全有限且逐样本精确零；旧票成功 0，正确授权后有效非零。另查失效布局和迟到通知，不宣称末检与写出原子。AU 退役交 003。

## r1 执行计划 · 仅在单项委托后生效

**范围**：一名新 VAL 串行完成下列三组，不分派、不提交。基线 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`。工作树 `/Users/elephant/Developer/experiments/AudioStage-v3.9-dev` 仅取任务文档与固定 Git 对象。每组先冻结输入、期望、正反对照及事件顺序，再读测试、生成夹具。按组独立编译，前组的结果不作为下一组的期望。不得运行主程序、SwiftPM 或任何原有测试套件。

| 顺序和过滤器 | 保持生产判定的最小切片 | 必须看到的反证或观测 |
|---|---|---|
| A `controls` · 2、3、4 的恢复部分 | 原样取 `OutputControls.protect/apply`、`VolumeMirror.seed/changed`、`RouteRecoveryStore.activate/restore/relinquish` 及其内部依赖。禁编入 HALOutputControlIO 和 SystemDefaultOutput 真实现；显式注入假 IO、假默认输出与本组临时 JSON URL，去掉真实默认参数 | 无播种与已播种使用相同首个 mute 事件；分别记录首次及重复后的写次数、回读。检查保护期上调拒绝、原值 0.625 不变、0.70→请求 0.66→回读 0.68、无效写及左右部分失败。模拟两次旧读后才变更，与同步成功、第三设备、仅 preparing 比较；重建 store 后独立查 journal 和真实的假输出值 |
| B `routing` · 1、2、3、4 的控制面 | 从 AppController 逐方法提取 `prepareVolumeSession`、`confirmFirstSignal`、`allowUnverifiedOutput`、`updateStandbySchedule`、`cancelStandbyTimer` 及必要依赖，保留主执行器和判断顺序。接入 PreferencesStore 会话方法、VirtualReceiverManager 的选择/播种/代次/通知处理、Coordinator 的 `transition` 和 `stopForConfiguration`。只将外部依赖换成可控接口 | 从固定 DAC 确认失败至等待、拒绝或显式允许，区分未授权、未播种、监听已生效。分别在 30 秒前、截止和首个活动通知前记录 Tap 状态，另测待机被唤醒取消。旧代通知先投递与后投递；同名实体与真实身份代号调换枚举顺序。必须记录候选选择、写请求、写结果和恢复，不以找到候选推定发生写入 |
| C `render` · 5 | 保留 `processIO`、票据、gate、布局核验及最终写出。排除 `registerIOProc` 和 `TapInputLayout.resolve/widths` 的设备查询；仅合成 Stereo ABL、内存假 render block、无房间/内建 HRTF、无 AU 实例 | 双耳使用不同可辨非零信号，输出预填哨兵；先证稳定可透传，再由假块在首检后挂起，主执行器完成设票并回执后才返回。无设票同序正对照、旧票拒绝、正确放行和布局失效分列。检查整块两耳、边界哨兵、最大绝对值、首个非零位置。不可用 sleep 模拟到达 |

### 约束与证据等级

- A 的直接方法测试不能证明 B 的生产调用顺序。B 不实例化完整 AppController，其属性默认创建真实管理器。只在隔离副本注入无系统调用的依赖：每次重建的内存偏好字典、双端假 IO、空白设备清单、合成进程活动、通知队列、记录 Tap 生命周期的假 PipelineHardware、报警/展示记录器及手动推进的时钟。虚拟时间替换等待点，保留取消和复查，不能删除 guard、绕过真实代次判断或把模拟销毁写成已发生的系统泄漏。明确标出未穿过的上层入口。
- C 只允许 Swift 数据结构、SDK 类型/常量、内存操作和进程内同步；必须从非主执行器调用回调。未用空间引擎以不可触发的类型替身满足编译；若进入则终止该组并报告。运行时不得创建系统音频对象、监听器或设备。控制面与回调握手各设有限超时和失败释放；不到屏障即无效，禁止忙等。B 的注入不得改 C 的票据逻辑。
- 每组每种排序从新初态执行，至少一次有效正对照和一次目标序列；可复现反例以相同初态再确认一次。列全分母与失败，不用次数证明触发率。原方法切片＋受控接口只支持相应层 E3；未编入的方法、只读时序与仅有替身推演分列 E2 或 E0。宿主接缝不足时明确止于哪一行，不能通过重写状态机把未知变成通过。没有被授权的路径不补跑。

### 文件与命令白名单

1. 按共同边界只读核对 Git，缺工具或有其他重载、隔离路径异常先停。用户须为本项留出一个独立 LOAD-2 窗口，禁并行构建/基准/建模；未确认则等候。执行时 `umask 077`，先检查父路径真实、无符号链接且拟建路径不存在。用不带 `-p` 的 `mkdir` 排他创建本人交接 `docs/tasks/AS-039-VAL-001/r1`，记录 Running；隔离根固定 `R=/private/tmp/AS-039-VAL-001-r1-897f1be`，同样排他创建并复核归属、权限 0700。已存在即停，不接管、不换路径重试。根内仅 `original/` 和各组 `controls/`、`routing/`、`render/`，每组隔离 `src/`、`state/`、`home/`、`tmp/`、`cache/`、`out/`。不使用任何 UserDefaults suite、真实 HOME、标准配置或仓库 `.build`。
2. 允许 `git --no-optional-locks status`、`git rev-parse/cat-file/diff/ls-tree/grep/show`、`rg`、`ls`、`stat`、`pwd`、`command -v`、`shasum -a 256`、`cmp`、`diff -u`、`awk` 及只读文件检查；`git show <完整 SHA>:<相对路径>` 仅导出下列受审 Swift 文本到 `original/`，取后核摘要。禁止归档整仓、checkout、工作树操作。仅在 `R` 内写夹具与切片，可用编辑工具或 `python3 -I -B` 标准库做本地文本提取、对照和统计，不启动外部程序。共享树仅本人 r1 的 `STATUS.md` 与 `REPORT.md`，无其他附件。
3. 导出范围相对 `Sources/AudioStage/`：`App/AppController.swift`、`Persistence/PreferencesStore.swift`；`Audio/` 下仅 `OutputControls`、`RouteRecoveryStore`、`VirtualReceiverManager`、`AtmosClock`、`AudioPipelineCoordinator`、`PipelineHardware`、`CoreAudioHelpers`、`ProcessTapManager`、`RealtimeRenderEngine`、`RenderEvents`、`RenderLifetime`、`TapInputLayout`、`AUOutputSafety`、`PartitionSchedule`、`LookaheadPeakLimiter` 的 `.swift`。真实 HAL、Tap 管理器、AU、控制器初始化及持久化默认入口只读，不能整文件编入。其他生产文件限静态查类型和调用点；`Tests/AudioStageTests/` 下 SafetyTests、RouteRecoveryTests、RouteVolumeIntegrationTests、RouteTransactionTests、RenderLifetimeTests 仅对照断言，不导出或执行。
4. 每组只生成 `src/UnderTest.swift`、`src/Fakes.swift`、`src/Probe.swift`。逐段列原方法、行号、仅允许的依赖替换及差异；复核默认参数、全局初始化、析构和错误路径，确认真实音频/配置/网络入口不可达，再编译。仅允许本机 `xcrun --sdk macosx --show-sdk-path` 取得 SDK。下列为**未来命令模板**，不是当前执行许可。`G` 必须是上表一个过滤器，`D=$R/$G`。先在 D 内核路径，`SDK` 为上一步结果；不用 shell 通配、其他可执行文件或任意参数。编译失败只在组内修夹具，不改受测判断。

```sh
cd "$D" || exit 1
/usr/bin/env -i PATH=/usr/bin:/bin HOME="$D/home" TMPDIR="$D/tmp" CLANG_MODULE_CACHE_PATH="$D/cache" \
  /usr/bin/swiftc -parse-as-library -swift-version 6 -O -sdk "$SDK" -target arm64-apple-macosx26.0 \
  -module-cache-path "$D/cache" src/UnderTest.swift src/Fakes.swift src/Probe.swift -o out/probe
/usr/bin/nm -u out/probe
/usr/bin/otool -L out/probe
```

5. 编译失败不得运行旧二进制。结合完整切片审查与符号/依赖清单，确认不存在实际 HAL、音频单元创建、系统配置、外部进程、网络或指向隔离外的业务读写；仅框架类型链接不是设备调用，符号扫描本身也不是隔离证明。证据不清则停。只运行本组 `@main` 明确匹配参数的用例，未知或空参数必须拒绝，不得回退全量：

```sh
/usr/bin/env -i PATH=/usr/bin:/bin HOME="$D/home" TMPDIR="$D/tmp" \
  "$D/out/probe" "$G" "$D/state" > "$D/out/events.txt"
```

6. 每次重跑使用组内新的独占结果名和空状态子目录，禁覆盖前次证据。结束交付每个排序的脱敏事件表、输入、调用栈边界、实际命令、摘要、切片重建方法和最小反例。报告应能独立复核，不依赖临时文件幸存。隔离根保留至主会话验收后另行确认处理，不自行删除。执行中遇到新高危路径立刻停止相关操作并通过对话告警；被测保护按设计出现的合成反例须记录和及时告知，不作真机复现。交接冻结后停止，技术审核不自动开启下一项。
