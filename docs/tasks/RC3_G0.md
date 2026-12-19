# AS-039 · RC 3 G0 共同合同

2026-12-20 · AS-LEAD-01。仅 G0。配合本人 `docs/tasks/<完整 ID>/BRIEF.md`、最新路线图末行及用户单项委托执行。不是旧 AUD/VAL 的继续，也不是生产修复委托。历史报告已归档，不操作任何旧工作树、隔离根或临时探针。结果必须可由今后集成者独立复验。

## 领取、身份与停止

1. 新会话从 `D=~/Developer/experiments/AudioStage-v3.9-dev` 启动。只读 D 的 AGENTS、[工程 SOP](../standards/ENGINEERING_SOP.md)、[协作](../standards/ai-sop/COLLABORATION_SOP.md)、[复核](../standards/ai-sop/REVIEW_SOP.md)、[资源](../standards/ai-sop/RESOURCE_POLICY.md)、本页及本人任务书；路线图只取 `rg '^\|' docs/plans/post-v3.8.0/README.md | tail -1`，首格必须 `AS-039 G0 Open`，明列本人完整 ID、r1 和范围。用户必须指名一项，只有一位执行者。未获授权、错误工作区、分支、任务或轮次、重复领取、路径异常均不写，直接对话回 `ID / 未领取 / 原因 / 解除条件 / 在途资源`。不得读控制台、其他执行者文件或历史报告，独立给出反证，声明已知假设。
2. 从 D 核 `pwd -P`、`git rev-parse --show-toplevel`、分支 `development/v3.9.0`，核父链无符号链接、本人目录受控。委托允许身份核验后先登记：`umask 077`，不带 `-p` 的 `mkdir` 排他创建 D 内 `docs/tasks/<完整 ID>/r1`，已存在即停。复核本人所有与 0700 后立即写本人 `STATUS.md`：Running、技术核验中、未占用窗口。D 内仅能另写同目录 `REPORT.md`；不预建其他文件。严格只读不写。身份通过后的技术阻塞在权限仍有效时写 Blocked、已做/未做、最小解除条件与资源情况，同时在对话告警。正常等槽为 Running 而非 Blocked。恢复须原执行者经负责人确认、用户重新授权，核原状态和写集，不能自动重试或接管。
3. 固定输入 `C=d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147`，其 `Sources`、`Tests`、`Resources/Info.plist` 对象依次 `2e0a42f0eb281ba95921d8713c0eedb630608661`、`6a609eb522cbcc5b08670c0fade3307b1652c888`、`d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`，与 RC 2 `0a0d070` 一致；模板 3.8.0/1，交付版本 3.9.0/390.0.9 不是模板预期。D 的 HEAD 可含派工文档，`git diff --name-status "$C" HEAD -- Sources Tests Scripts Tools Resources Package.swift` 与限定工作区/索引差异必须为空。记录完整 D HEAD。只查本人和限定路径，不因无关交接文件停工。按任务书读 C 的点名源码，再将预期、反例、触发证明、分母和不可证明项记入状态，之后才看点名测试。
4. 只读 Git 用 `--no-optional-locks` 的 status、branch --show-current、rev-parse、cat-file、show、ls-tree、grep、diff、worktree list。允许点名文件阅读、文本编辑、rg、nl、head、tail、pwd、stat、ls、id、umask、mkdir、command -v、shasum、cmp；限制输出避免工具自动溢出。不执行被审脚本或其片段、不装工具、不联网、不碰用户配置、真实 HAL/AU/应用、系统设备、音量、真实日志和音乐；要核工具只查本项所需，独立执行者不查实际安装或无关进程。不得暂存、提交、切换分支、另建工作树、合并、清理别人文件或扩权。缺工具或新危险先停报。

## RES · LOAD-0

仅在 D 读取 C 的 Git 文本，**不导出，不写代码，不编译运行**，无独立构建根和计算窗口。只回本人两份交接。给出行号与方法、现有可达入口、不能由当前证据证明的部分、最小测试接缝和失败/成功排序；证据上限 E2。不得写同名 DEV 文件或自行转执行。

## DEV · LOAD-1 和受限 LOAD-2

- 仅使用负责人预建的本人 W。核真实路径、对应分支、`git rev-parse HEAD` 必须精确 C、`git --no-optional-locks status -sb -uall` 首次为空工作区，确认 W 与 D 共用同一 Git 仓库。W 不含新派工材料，任务书与末行始终取 D。禁止在 D 生成测试代码、缓存或运行构建。**只新建本人 BRIEF 指定测试文件，003 另有接缝草案限制。** 不接触他人 W。禁止实现修复、改变当前错误行为、预期失败标记、跳过、放宽断言或修改已有测试。
- LOAD-1 写 Swift Testing `@testable import AudioStage` 的持久回归，测试名全英文，私有替身，独立初态，方法可直接进入后续主测试套件。测试先跑正对照再目标，每个目标至少两份独立初态；断言必须在目标操作之后读真实副作用，不依赖本机时序、绝对路径或字典顺序。未进目标分支、编译报错、异常退出、过滤不到测试或对照失败不算预期红测。无后台任务、未回收资源、真实默认实现或新增 unchecked；不用 sleep 或忙等替代握手。
- 仅对明确允许编译的任务：核本地 `swift`、`xcrun` 和 CLT TestingMacros。W 下 `.build`、`.swiftpm` 首次必须不存在且非链接，创建独占 `.build/g0`（B），在其下逐个创建 `home tmp cache config security scratch modules evidence`，核 0700、真实路径和归属；SwiftPM 仅允许本 W 忽略的构建元数据和 B，禁共享目录与用户配置。业务数据只限任务书许可。检测路径、默认参数、初始化、错误和退出路径，不能仅依赖 HOME 隔离。只在 W 执行下列命令，包无外部依赖。`SUITE` 必须为本人指定的唯一套件名；检查测试发现无真实业务副作用，新测试明确注入假依赖，禁运行其他套件。缺工具、需要扩展访问或不能证明隔离则停。

### 计算许可

- 确认无其他构建、重计算、建模、基准或设备专项后，按用户点名授权：A=DEV-001、B=DEV-002 可先并行，C=DEV-005 在前两项无异常且用户明确允许第三项时可并行，D=DEV-003 需负责人先审接缝再单独开放，**本轮尚不准编译 003**。全局上限 4，不自动加量。未获窗口时仅准备，写 `Running · 待窗口，未编译`，对话返回，不轮询。恢复时复核本项与最新授权。每槽限一项、一条前台命令，`-j 1`，禁后台与多次并行试跑。异常压力、超时、争用先收尾，记录无效样本并退回低并发重审。失联不抢占。

```sh
# 仅 W 内；W 为本人已核绝对路径。B 与 SUITE 在调用前核对，不使用占位符直接运行。
B="$W/.build/g0"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

每次记真实退出码，保留日志，勿把预期断言失败吞作成功。仅当测试夹具编译错误或夹具断言本身不成立，才可在本人写集修订后同命令改新日志序号，记录原失败、原因、差异。权限拒绝或超时不得自行重试。不得运行 app、真实 AU、历史脚本、基准、整套测试或改 `Package.swift`。

## 提交与复核

检查 W 的实际差异和所有新文件，`git diff` 不含未跟踪文件，须另查 status、全文与 SHA-256；D 限定路径不变。DEV 不在分支提交，由负责人核对固定 C 与 W 的精确内容后另行集成，保留 W 与证据。报告含原始测试名、场景、命令、退出码、实际断言位置与数值、未覆盖、代码及输出摘要、解除或回退方式；RES 交调用链和可证伪测试表。文档用相对路径与 W/B 代号，不写用户名或本机私人路径。明确标记未运行，不捏造结果。

前台退出、任务汇合后记资源是否释放。`REPORT.md` 末行精确为 `FROZEN <完整 ID> r1 d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147`，复读、算 SHA-256，最后在 `STATUS.md` 记摘要、局限、窗口释放和 Submitted。提交的是证据，不是产品通过；冻结后停，不接力。受阻不伪造 Submitted。
