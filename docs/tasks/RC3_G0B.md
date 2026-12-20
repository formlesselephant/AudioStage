# RC 3 · G0 第二批 · 历史派工入口

> **Closed · 2026-12-20**：七项 r1 已验收归档，A–D 全部释放。以下转发文字、计算和执行许可全部失效，禁止重复领取、重跑或清理。见[审核汇合](../plans/post-v3.8.0/rc3903-g0b.md)。

2026-12-20 · AS-LEAD-01。第一批已关闭，控制台旧指令全部作废。**从开发根 AudioStage-v3.9-dev 启动，每项一个新会话；只转发相应单行。** 先发三项无需计算的委托；确认无其他重载后可同开 A/B；稳定再发 C、D。若用户不想试四并发，也可等前一项释放再发，不必同时跑。

## 用户转发区

- [存储复核](AS-039-RES-016/BRIEF.md)：`委托 AS-039-RES-016 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记，LOAD-0 独立静态复核，只写本人状态与报告，冻结即停。`
- [待机与虚拟静音](AS-039-DEV-014/BRIEF.md)：`委托 AS-039-DEV-014 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记，LOAD-1 仅写本人测试草案和交接，不编译不改生产，冻结即停。`
- [增益提交](AS-039-DEV-015/BRIEF.md)：`委托 AS-039-DEV-015 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记，LOAD-1 仅写本人测试草案和交接，不编译不改生产，冻结即停。`
- [空间切换](AS-039-DEV-010/BRIEF.md)：`委托 AS-039-DEV-010 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记。确认无其他重载，允许并行 LOAD-2 A，限本人测试和交接，点名运行，冻结即停。`
- [房间缺声道](AS-039-DEV-011/BRIEF.md)：`委托 AS-039-DEV-011 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记。确认无其他重载，允许并行 LOAD-2 B，限本人测试和交接，点名运行，冻结即停。`
- [Guard](AS-039-DEV-012/BRIEF.md)：`委托 AS-039-DEV-012 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记。确认此前负载正常，无其他重载，允许 LOAD-2 C，限本人测试和交接，点名运行，冻结即停。`
- [AU 输入](AS-039-DEV-013/BRIEF.md)：`委托 AS-039-DEV-013 r1，按 docs/tasks/RC3_G0B.md 与本人 BRIEF 先登记。确认此前负载正常，无其他重载，允许 LOAD-2 D，限本人测试和交接，点名运行，冻结即停。`

## 本批合同

与本人 BRIEF 及用户点名委托共同生效。[首批共同合同](RC3_G0.md)中身份和停止、只读命令、证据、编译隔离及冻结程序继续适用，**以下完整替换旧批次、输入、工作树、测试写集和窗口分配**。不复用旧委托，不按首批的 ID、末行、版本或目录执行。委托前只核本页、本人任务书、D 的 AGENTS 与规定规范、路线图最后表行，不读控制台或他人材料。已获准先登记，核好 D 的真实路径、分支、用户身份委托、末行 `AS-039 G0B Open` 明列本人 ID 与 r1、本人独占交接路径，才在 D 排他创建 `docs/tasks/<完整 ID>/r1`（0700）并写 Running。先登记再核技术输入。身份或路径不明不写；受阻需对话告警，不能自行续跑。

- D=`~/Developer/experiments/AudioStage-v3.9-dev`，分支 `development/v3.9.0`，派工前基线 `4cb1a1b22c89e5ed9cce7bf2754654192d2edae8`。D 只核本人的交接区和基线→D HEAD、索引与工作区限定 Sources/Tests/Scripts/Tools/Resources/Package.swift 无差异。**不要比较 D 与 W 的整棵 Tests 要求相等**。D 可有文档提交和无关未提交改动，不碰。D 仅本人 STATUS、REPORT 可写；无权改计划或暂存。
- 本批统一输入 **C=`717149b7f4c4d73fcec53e1f54248f88bdb13787`**，从上述 D 基线仅增加 `Tests/AudioStageTests/IsolatedFixture.swift`，Tests 树 `d67c2ce2c6d669a0b2dd091592f2363babe94dea`，Sources 与模板仍为 `2e0a42f0eb281ba95921d8713c0eedb630608661`、`d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`。模板 3.8.0/1 不等于制品。核 C 的父节点、对象和唯一差异。RES-016 另有点名固定 Git 对象，无 W。DEV 的 W 为 D 同级 `AudioStage-g0b-NNN`，分支 `rc3/g0b-NNN`，NNN 为本人三位号。核共库、干净、HEAD=C；所有工作树与任务书均已准备好，禁止另建。读取 C 下本人点名原件；DEV 可核 Package.swift 和 IsolatedFixture.swift。禁止查看其他 W。不得由 W 内较早文档重开旧批次。
- DEV 只新建 `W/Tests/AudioStageTests/<本人 SUITE>.swift`；014/015 只写草案，建议生产差异只在 REPORT，未编译未执行，**不要求跑出红测**。010–013 仅指定窗口 A/B/C/D，许可不互转，同机至多四项，异常压力先停止加量。只读本批合同与本人资料，不读历史报告、控制台或其他会话。先在 STATUS 记录原理与判据，后看点名测试。拒绝真实设备、default/suite、AU 实例、历史脚本、用户素材、外部网络及任何生产修改。
- 仅 010–013 可按首批合同的隔离目录规范在各自 W 用 **B=`$W/.build/g0b`** 创建八个子目录，核 TMPDIR 无链接、绝对、本人所有、0700，与下面显式变量一致；不回退系统目录。仅 011 可在 `IsolatedFixture.withDirectory` 独占根内建合成 IR。其余业务数据纯内存。禁止多套件、真实插件及系统应用调用。口令与权限询问超时不得重试，只有确属夹具编译或夹具逻辑错误才修本人文件、保留原日志并换新日志号。以下是本批唯一构建运行命令，限指定 SUITE，不能将退出 1 本身视为红测。

```sh
# 在本人已核 W 内，umask 077；W、SUITE 和私有目录已核。
B="$W/.build/g0b"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

按原合同写清方法、正反对照、分母、原始证据与摘要、局限及资源。**末行改为** `FROZEN <完整 ID> r1 717149b7f4c4d73fcec53e1f54248f88bdb13787`，复读、SHA-256、最后记 Submitted 与窗口释放；停，不自行修复、提交、清理或继续。RES-016 同样冻结在共同 C，另列增量对象。负责人统一核验。
