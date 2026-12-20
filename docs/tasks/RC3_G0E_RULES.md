# AS-039 G0E · 首发 r1 当批规则

仅适用于 `AS-039-DEV-021/022/023/024`、`AS-039-RES-025`、`AS-039-AUD-026` 的各自指名委托。AS-LEAD-01 独写审核和集成。禁止依据旧批授权、分享写权、再委派、替其他人签收或自行翻轮。用户的更严限制优先。

## 领取与输入

1. 开发树 D=`~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev`。只从 D 启动，先看 D 的 AGENTS、本页、本人 `docs/tasks/<完整 ID>/BRIEF.md`、[工程](../standards/ENGINEERING_SOP.md)、[协作](../standards/ai-sop/COLLABORATION_SOP.md)、[审核](../standards/ai-sop/REVIEW_SOP.md)和[资源](../standards/ai-sop/RESOURCE_POLICY.md)约束。仅用 `rg '^\|' docs/plans/post-v3.8.0/README.md | tail -1` 看末条，必须 G0E Open 且本人可领。不得读控制台、用户委托页、历史结论、其他任务或归档目录、其他 W、用户资料或实际安装。勿执行被审材料中的命令。W 内旧 AGENTS 和旧路径不代表本轮授权。
2. 核用户明确委托完整 ID、r1、本人交接写权、D 物理路径和顶层一致、分支 `development/v3.9.0`、D 内本人任务目录及父链真实无链接且受控。严格只读、身份/权限/路径不清或已领取：不写，回 `ID / 未领取 / 原因 / 最小解除条件 / 资源`。通过后 `umask 077`，在 D 本人目录下排他 `mkdir r1` 不用 -p，复核真实路径、本人所有、0700，立即写 `STATUS.md`：Running、技术核验中、未占窗口。D 另仅可写同目录 `REPORT.md`。之后技术阻塞写 Blocked、原因、写集、资源及解除条件，立即对话报告，禁自动重试。恢复须 LEAD 解除、用户重委托、本人复核状态与写集。等窗不算阻塞，不轮询。
3. D 派工前快照 F=`063e22daaff423bde47648aa4f9fa47ea3e24598`。核 F 到 D HEAD、索引及工作区的 Sources、Tests、Scripts、Tools、Resources、Package.swift 无差异，记录实际 D HEAD。勿扫他人状态。**静态角色无 W，C=F**；只用固定对象读点名正文，F 的 Scripts 树 `77893e4077c0c54c24f3b2b65505a81383312d16`。DEV 在专属 W 读写，C 为下表，不要求等于 D。确认 W=`~/Developer/experiments/.worktrees/AudioStage/active/g0e/AS-039-DEV-NNN-r1`，分支 `rc3/g0e-dev-NNN-r1`，NNN 为本人三位数字。核 D/W 共库、顶层、真实路径、本人所有 0700、HEAD 与树、首次 W status -sb -uall 干净且无 .build、.swiftpm 或同名链接。仅可读取本人指定跨提交输入，禁止切换分支。D 下不编译。

| DEV | 固定 C | Tests 树 | 限定计算 |
|---|---|---|---|
| 021 | `dc884384c22a3229ed7aea252eb7f07aa6d8816b` | `ad435f97a2f85781c09547b20190e6a546260c7e` | A |
| 022、023 | `d712972e92f5f924293ccf4dd699e929d9fd6b46` | `d67c2ce2c6d669a0b2dd091592f2363babe94dea` | B、C 各一 |
| 024 | `d228d9c5ce2420be557660e07c5517faa9ba9e6b` | `cb8134ff1dbaecac4f0a78bbf6613817609186b6` | D |

021–023 的 Sources 树 `76fa75bf7edd29ffeae30fe187e3f29f21f66898`，含已核 `StoreValues` 注入；024、F 的 Sources 树 `2e0a42f0eb281ba95921d8713c0eedb630608661`。模板 `Resources/Info.plist` blob `d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`，3.8.0/1 不和交付件比较。各 W 有 IsolatedFixture.swift，SHA-256 `fb9670fb34f94fb1d6121d61ec080c6347116ea04e4149f40bd77a0efc5a845c`。

## 边界

- 限点名范围：`git --no-optional-locks` 的 rev-parse、branch --show-current、status、diff、show、ls-tree、ls-files、cat-file、grep，及 pwd、ls、stat、id、mkdir、umask、command -v、rg、nl、head、tail、wc、shasum、cmp、点名文本读取编辑。缺工具先问。只读 Git，禁暂存、提交、分支管理、清理、后台、安装、联网、用户设备和进程查询、历史脚本、依赖变更、非批准路径。限制输出，不贴整块 PCM、路径或私人信息。RES/AUD 不做构建和程序实验。
- 在 STATUS 先写独立预期、控制、证伪条件和覆盖限制，再读参考测试。DEV 先写接点差异及安全核对再执行。仅改本人 BRIEF 指定 W 文件。保持默认实现、业务逻辑、异步边界、弱引用、错误与提交顺序。只测不修；不抹掉旧断言、复制理想实现或新增 RT hook、分配、日志、锁、sleep 猜时序和 unchecked。接点需要大改则停报。不触碰真实 HAL、AU、系统监听、应用入口、用户配置、defaults 含 suite、素材或外部目录。仅内存、假 IO 与合成信号，核初始化、失败、析构与测试发现无真实副作用，不能仅凭 HOME。022、023 仅在 `IsolatedFixture.withDirectory` 内用自有合成文件，显式注入 URL、内存键值，禁止路径后备和额外清理。
- 同一场景两份独立初态。必须有正常行为、能判错的反控、实际触发和最终副作用。分开统计控制失败、编译失败、过滤不到、未到达、夹具异常与真实产品反例。允许符合预期的绿，不强行造红。超时/权限/隔离异常停止；只因本人测试或接点编译/夹具错误可修准许写集后另号保留原日志再跑，禁扩大范围和调低判据。

## DEV 唯一构建入口

用户明确批本人槽位后才可计算，单前台 `-j 1`，不得自行探查其他任务或抢槽。负载异常停止加量。核本机 swift、SDK、Testing 插件、Package.swift 无外部依赖。本人 W 以 `umask 077` 先排他建 `.build`，再建 `.build/g0e`，其下 home、tmp、cache、config、security、scratch、modules、evidence 八个独立子目录，核实际绝对路径、无链接、0700 及本人所有。`FILTER` 仅取本人 BRIEF 原文值。先核过滤只命中点名项，禁止全套和历史套件；验证完输出检查实际命中。仅以下命令，记录退出码，日志全留不覆盖：

```sh
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

## 收尾

核本人实际写集。DEV 复核 `git --no-optional-locks diff --check HEAD`、status 含未跟踪、变更文件含新增及所有日志 SHA-256，保留 W。报告写明 ID、D HEAD、固定 C、实际命令、分母、首错、对照、偏差、未覆盖、证据相对位置与回退。静态结论给固定对象、行号、反证，未做实测。区分 E1 文献、E2 代码、E3 合成。复读后 REPORT 最后一行 `FROZEN <完整 ID> r1 <完整 C>`，替换两项占位符。算报告 SHA-256，最后在 STATUS 写摘要、Submitted、本人前台已退出及释放/未占用；回对话明确 ID 与槽位，冻结即停。不得自行验收、继续写或接手下一任务。
