# AS-039 · 002–007 r1 无声验证执行合同

仅与[共同规则](VALIDATION_RULES.md)、本人 BRIEF、路线图末行及用户单项委托取交集。所有阶段均未自动启动。008 无本页权限。

## 并行与资源

- 六个独立会话可同时做 LOAD-0 身份/源码核对、冻结独立期望，以及获准的 LOAD-1 导出、手写夹具和静态核对。008 可并行静态。准备委托止于此：在 STATUS 写 `Running · 准备完毕，等待 LOAD-2，未编译`，对话返回，不轮询、不占进程。若已同时获本人有效计算窗口可直接接续。
- 两个具名计算窗口，A 默认 002 → 006 → 007，B 默认 005 → 003 → 004。顺序为建议，非自动接力。每槽仅一项，每项同时只运行一个前台编译或探针；不得并行子构建、后台保留或借用另一槽。**只有用户按 ID 明确确认本人窗口且无其他重载，才可进入 LOAD-2**。首次双开还需明确同意双槽；否则全机仅串行一个。开始和恢复时核最新委托、源码、归属、本人状态及窗口；从准备接续用原会话原路径，不重建 r1。超时、失联、暂停或缺记录不代表已释放。不得查阅其他执行者状态代替调度。
- 只测确定性值和握手顺序，不测时间性能。出现争用、资源异常或屏障超时，停止增加负载，释放本人等待者，报告受影响样本无效并保留失败证据，待负责人重新协调单槽；禁加长等待凑通过。主会话核实前一任务无在途、明确释放后才可建议该槽下一项；不得与其他构建、建模、基准、设备实验重叠。无需等另一槽报告或正式审核归档。

## 准备白名单

1. 只用本地只读 Git（`--no-optional-locks` 的 status 限源码路径、rev-parse、cat-file、diff、ls-tree、show、grep）、文本读取/搜索、`pwd -P`、`command -v`、`ls -ld`、`stat`、`id -u`、`umask`、`mkdir`、`cmp`、`shasum -a 256`、点名文档和组内文件编辑。`python3 -I -B` 仅标准库文本/数据处理、路径核验及生成夹具，不启动外部程序、访问网络或执行仓库代码。身份核验按共同规则；工具缺失先问。先在本人 STATUS 固定独立预期与可推翻条件，再读点名测试。仅用 `git show` 或 `git grep` 参考固定对象 `Tests/AudioStageTests/` 下本人列名文件，禁导出测试、照搬期望或执行。
2. `umask 077`。本人 BRIEF 明列唯一 R 与组 G。先核 `/private/tmp` 真实目录，R 缺失且非链接，用无 `-p` 的 `mkdir` 排他创建 R，复核实名路径、本人所有、0700。只建 `R/original`、`D=R/G` 及 D 下 `src state home tmp cache out` 各目录，逐层核验。不得接管已有目录或写入他人根。组无共享可写状态；原始导出只读；场景初态独立。业务数据只允许在明确批准的本组 state 下，禁链接、真实目录、用户输入路径与向外解析。每组仅新建一次运行结果；重跑另核准，失败证据不覆盖。
3. 导出路径相对 `Sources/AudioStage/`，本人清单每项追加 `.swift`。仅选必要文件，逐个 `git show "$C:Sources/AudioStage/$f.swift" > "$R/original/${f##*/}.swift"` 到新文件，用同一对象二次输出比对并记摘要。C 取共同规则。**公共可选 RENDER 清单只对声明引用的任务有效**：`Audio/{RealtimeRenderEngine,RenderLifetime,RenderEvents,TapInputLayout,AUOutputSafety,PartitionSchedule,LookaheadPeakLimiter}`；`GRAPH` = RENDER 加 `Audio/{AudioPipelineCoordinator,PipelineHardware}`。花括号为枚举，非命令通配。
4. 仅生成 `src/UnderTest.swift`、`src/Fakes.swift`、`src/Probe.swift`。抽取原方法与必要依赖，列行号、拼接顺序、替换及差异；仅允许注入 IO、时钟、工厂和受控屏障，替换无关系统依赖、放开切片访问、添加只读观测。保留判定、键、顺序、取消和失败语义，不得另写目标逻辑。不可隔离则不运行该路径，写明影响；核心入口不可达或需扩权则 Blocked。
5. 无真实 UserDefaults（包括 suite）、标准目录、AppController 整体、默认 HAL、IOProc 注册、设备查询、AU 实例化/扫描、文件监听、窗口、外部进程或网络。仅内存字典替代 defaults；仅内存 ABL、原子、纯数学、必要的 Accelerate 和假 block，不调用硬件。审查所有初始化、默认参数、析构和错误路径；禁把 HOME 改写当沙箱。Swift 6 不新增 unchecked 逃脱并发检查。只有 BRIEF 点名的 state 临时数据可读写；缓存等工具产物不得作业务输入。

## 切换 LOAD-2 后的唯一动态命令

先核 R/D、cwd、三源、工具、空状态与空输出，`G` 必须精确为本人过滤器。入口必须拒绝缺参、额外参数、错误组或非本组固定绝对 state 路径。先审源码，再编译；编译失败只改夹具，保留诊断，不改判据。分步执行：

```sh
SDK=$(xcrun --sdk macosx --show-sdk-path)
D="$R/$G"
cd "$D" || exit 1
/usr/bin/env -i PATH=/usr/bin:/bin HOME="$D/home" TMPDIR="$D/tmp" CLANG_MODULE_CACHE_PATH="$D/cache" /usr/bin/swiftc -parse-as-library -swift-version 6 -O -j 1 -sdk "$SDK" -target arm64-apple-macosx26.0 -module-cache-path "$D/cache" src/UnderTest.swift src/Fakes.swift src/Probe.swift -o out/probe
/usr/bin/nm -u out/probe
/usr/bin/otool -L out/probe
```

逐项核对未定义符号和依赖，对真实音频、配置、文件写入或进程入口不能解释即停。通过才执行本组一次，不可串成自动运行脚本：

```sh
/usr/bin/env -i PATH=/usr/bin:/bin HOME="$D/home" TMPDIR="$D/tmp" "$D/out/probe" "$G" "$D/state" > "$D/out/events.txt"
shasum -a 256 src/UnderTest.swift src/Fakes.swift src/Probe.swift out/probe out/events.txt
```

禁 SwiftPM、仓库构建、历史脚本、整套测试、消毒器、压力、基准。每序列从新初态运行，至少正对照和目标各一次，目标组内独立重复一次；记录未达、异常和分母。阻塞点须有到达及释放双向回执、有限超时和失败收尾，不能忙等或靠 sleep 猜顺序；真实控制时长可换虚拟时钟，必须证明消费到目标时点。PCM 核左右全段、有限、哨兵、首差和峰值。夹具直接注入仅证明下游，跨层结论必须同一条实测链路。

结束确认本人所有前台命令、任务和屏障已收尾，在 STATUS 单列窗口释放或持有原因；交接按共同规则。报告含原始证据行号、输入与可重建最小代码、独立参考、摘要、反证和未覆盖，不能仅链接临时文件。保留 R 至负责人验收后另行确认，不自行清理。预期合成反例及时告警、继续其他安全用例；真实越界危险立即停。
