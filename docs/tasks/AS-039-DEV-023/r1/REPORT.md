# AS-039-DEV-023 r1 · P03 一次读取失败与恢复

D HEAD 56fcd575e103cd5c53a2516b9541ee4bb47ae4af，F 063e22daaff423bde47648aa4f9fa47ea3e24598 到 D HEAD、索引、工作区合同六项无差异。W active/g0e/AS-039-DEV-023-r1，rc3/g0e-dev-023-r1，C d712972e92f5f924293ccf4dd699e929d9fd6b46。首次干净，共库、树、模板和夹具摘要匹配。未读可选历史测试。用户确认负载并批 C；未查进程。

## E3 本轮结果

有效 run-2 仅 TransientStateReadTests，7 项各两份独立目录、内存键与 saved-1/2。10/14 通过，4/14 反例，18 条断言不是 18 次故障。编译失败、过滤遗漏、控制失败、未到达、夹具异常均 0。原件由 Data 和 PropertyListSerialization 直接读，重开为同目录同内存键的新 store，非重启进程。旧 blob 键始终缺席，不把文件当旧键。设备 a、插件 p。

- missing、healthyUpdate、malformed、healthyMigration 各 2/2 通过。缺失读 nil 后可初存再存；健康旧值可主动更新为 factory，错靶全局注入未触发。结构损坏字节可读但不可解析，非 EIO，重开仍 nil、原字节不变。健康全局值可迁移，设备实体与重开值正确，源未改。
- retryWithoutSave 2/2：设备第 1 读 EIO 一次，nil、即时字节未变，迁移标志 true；第 2 读转发成功，重开恢复旧值，无全局文件。
- factorySaveAfterError 2/2 反例，日志 76–121：同样设备第 1 读 EIO 一次，nil 后原件仍完整；显式 save 后字节变化，直接解析和重开都是 factory，标志 true，无全局文件。不是读错本身删除，也不能用一律拒写满足健康更新。
- retryMigration 2/2 反例，首错日志 34、测试 228，日志 34–75：设备缺失，总读取序号 2 即首次全局读 EIO 一次，返回 nil，源字节即时和最终不变且仍能解析旧值，但标志从无变 true。轨迹设备→全局→设备，再试没有再读源；重开也 nil，未生成设备实体。是迁移机会丢失，不是源被删除。

## E2 可达性与限制

C 的 AUStateStore.swift:78–96、99–125 将读错、缺失和解析失败汇成 nil，无旧键回退时仍可置迁移标志；46–69、128–140 有效保存直接写。W 仅将 120 原读替换为同步闭包，默认仍 Data(contentsOf:)，仅显式 values 初始化可替换；未改 try?、解析、写删、标志或业务。AUPluginManager.swift:283–290 可回落工厂态，226–234 保存另有前置条件。本测试主动调用 save，不证明插件自动保存或 Void 能通知调用者拒绝。未测旧键有值、真实 AU、跨进程、写失败、多设备、自然发生率。无 E1 外推。

## 执行、偏差与回退

run-1、run-2 均构建完成、退出 1。首轮 14/14 夹具无效，首错 missing Code 260，12 例找不到预期文件、2 例读序列不匹配。仅修本人测试固定设备目录散列 e40c292c → 8601ec8c（64 位 FNV 低 32 位），不改判据；另号重跑。W 内实际命令如下，第二次仅改日志名为 run-2.log：

```sh
umask 077; FILTER=TransientStateReadTests
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

W `git --no-optional-locks diff --check HEAD` 通过，status -sb -uall 仅以下 M、??，隔离构建及日志保留。D 仅本人 r1 状态与报告。回退由 LEAD 留证后不采纳 W，或仅撤接点并移出新测试；未提交、清理或集成。

SHA-256：

- M Sources/AudioStage/AU/AUStateStore.swift `9eadd401f881e80242b2717f839e4c5d4216ec9ff1e4c3337cb22df4b64cd408`
- ?? Tests/AudioStageTests/TransientStateReadTests.swift `cfea67c916bf0b15d2f6e31764bc86b791a7cd0bbc70f89ea56d8bfdb95d575c`
- .build/g0e/evidence/run-1.log `2a6fa148a1ff4bfeefea10cd94336caf9ac1c6a93bcf28d99f90dec04602cd66`
- .build/g0e/evidence/run-2.log `7f1795b515331970f121e9e202916c70c1e85467d5c0f2ba1af748c9d46f887a`

FROZEN AS-039-DEV-023 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46
