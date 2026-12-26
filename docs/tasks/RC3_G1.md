# RC 3 · G1 修复合同 · 2026-12-26

AS-LEAD-01。用户在精简方案后明确「同意，开始吧，记得要并行操作提高效率啊，上限8个子会话」。只开 G1。主线先修 P02 恢复账本与 P03 存储；P01 静音、P05 统计独立准备并行，依赖满足后串接共享控制器。目标：换设备安全，数据和增益不串档；不穷举排列，不改调音或引入框架。不是 G2、真机、安装或发布授权。此页不单独授权领取。

## G1 首批 r1 · 共同约定

- 仅主会话指名的 T 号执行者持有本人完整 ID。D 为 `~/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev`，`development/v3.9.0`，以直接委托的签发提交 F 核对 D。W 为 `../../active/g1/<完整 ID>-r1`，`rc3/g1-dev-<三位编号>-r1`。C=`df3b0f1c2895e60c702f42e94b25379a6882acf2`，工程对照 `0a0d070`。只读 Git 用 `GIT_OPTIONAL_LOCKS=0`，禁外部 diff。先核 D/W 物理根、分支、共库、W 的 C、inode、本人 0700、无链接、含忽略项干净、无构建目录。D 允许核 D 的 AGENTS、本页、本人 BRIEF 及 `docs/standards/ENGINEERING_SOP.md` 的 F 与现行内容，必读四份全文。初检后不依赖 D 后续文档提交。只读 W 中 Package.swift、相关 Sources/AudioStage 及 Tests/AudioStageTests（含测试发现核查），另可只读本人 BRIEF 指定的仓库历史源码对象。禁扩读其他任务、控制台、路线图、历史结论、个人材料、其他工作树。协作、审核、资源按 v4.3.0，操作所需限制均已附，不沿链接扩读。
- 准入通过后仅本人在 D `docs/tasks/<完整 ID>/` 核父链、`umask 077` 排他 mkdir r1，记 `r1/STATUS.md` Running、基线、独立预期、失败对照和窗口；最后交 `r1/REPORT.md`。D 仅这两份可写。W 限本人 BRIEF 及 W 下 `.build/`。零共享索引或分支操作，禁提交、重置、清理。冲突、重领、路径或身份不符、危险、需扩权或改架构，立即停相关操作，向主会话告警交断点与最小决定；失权不写。普通局部问题自行解决，已知反例红测不算新告警。只要有有效独立反例就停止扩展，先测后修，不为合并牺牲安全；不改旧测试去迎合实现。
- 绝不接触真实服务、AU、HAL、默认或 suite 偏好、实际设备、路由、音量、用户文件、原始素材、联网、安装、启动/退出应用、放音、后台任务或全局配置。勿实例化真实 AppController 或注册真实观察器。测试使用显式内存替身、合成参数和本人临时根，只可在测试内清理本次排他创建的合成夹具。先核发现、初始化、退出和负控，不能只依赖 HOME。生产默认路径不能退化，应用英文；不在实时路径加锁、等待、分配、日志、析构或跨 Actor，不新增 unchecked。无第三方依赖。

## 运行和交接

每人 LOAD-1 独立准备；LOAD-2 按指名窗口，最多 4 个各 `-j 1`，先 A、B，C、D 需主会话另通知。共享机器上一般编译不作基准，不与已知的重载/独占测量争用。只在 W 运行，确认命令、过滤唯一和本轮窗口未撤回，单前台执行，不扫其他进程。`umask 077` 排他创建 `.build`、`.build/g1` 及其下 home、tmp、cache、config、security、scratch、modules、evidence 八个 0700 私有真实目录。每次日志递增不覆盖，记录退出码；仅限本人 FILTER，允许同滤镜红测、修复、复验和修编译/夹具错误。预登记后再查历史同类测试；允许为可测性先放等价注入并说明默认行为不变。旧基线已有可核反例可直接对照；新测试不能仅以编译错误作红测。

```sh
umask 077
B="$(pwd -P)/.build/g1"
SDK=$(xcrun --sdk macosx --show-sdk-path)
# FILTER 取本人任务书，N 从 1 开始
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

报告简写实际差异、首次失败/对照、最终命令与分母、未覆盖、接入接口、回退到 C、所有变更和日志 SHA-256（含新增文件）。核 `git diff --check HEAD` 和 `git status --short -uall`。报告复读后末行 `FROZEN <完整 ID> r1 <完整 C>`。STATUS 最后记摘要、Submitted、停写、前台退出、无后台、释放窗口。原件、缓存、日志留树；回复即停止，不再委派、自验收或改稿。主会话非作者核证，集成前另查写集与交界。
