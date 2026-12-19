# AS-039-DEV-002 r1 · P02 隔离红测 E3

C 见冻结行。D development/v3.9.0 HEAD fa9fa8af718b00706e61bdc0cebe0b7075e5dd56，三对象与合同匹配，限定路径无差异。W 同仓 AudioStage-g0-002 rc3/g0-002 精确 C，初始干净，终检 tracked 无差异，唯一未跟踪测试 `Tests/AudioStageTests/LateRouteClaimTests.swift`，已复读。未改生产、旧测试或索引。

## 观察与反证

已知 BRIEF 假设，读旧测试前预登记。`LateRouteClaimTests.lateClaimMustNotLoseRecoveryEvidence()` 显式注入私有假输出及独占 UUID 目录的 JSON。单方法先强制五项对照，再跑两份新初态。重建指同一假输出和 URL 上的新 store，不是重启进程。

run-2 对照 5/5 通过，以下为清理前状态，读序列含激活前采样：

| 场景 | 读 | 写尝试及结果 | 最终 UID / 账本 |
|---|---|---|---|
| 同步 | PVVP | P→V、V→P 均受理 | P / 无 |
| 第三方 | PVT | 仅 P→V 受理，不抢回 | T / 无 |
| 仅意图 | PVV | P→V 被拒，手选 V 后两次恢复均 false | V / preparing 同事务 |
| P 消失后重现 | PVVVP | P→V 受理，V→P 先拒留 restoring，再受理 | P / 无 |
| 手选 V 无账本 | 无 | 无 | V / 无 |

目标 2/2 同样复现。模拟 `VirtualReceiverManager.swift:280–284,227–229` 的失败补偿与启动恢复调用顺序，不实例化 manager。`RouteRecoveryStore.swift:53–68` 先读 P，P→V 唯一写受理，第一次旧读 P，抛 Virtual output not confirmed，文件为 requested。`restore()` 78–92 第二次采样仍 P，取值后假输出实际变 V；因返回值非 V 跳过写回，删除文件并返回 true。新 store 无账本直接 true，读序列仍 PPP。两个检查点均实际 V、文件不存在。测试第 170:25 行 `!result && retained` 共 4 次失败（2 初态 × 2 检查点），日志 success=true、evidence=false；不是 4 个独立样本。未决须报未完成并留同事务 P/V 非 preparing 凭据，不强制无条件写回或固定 store 总读数。

## 复验与资源

用户确认无其他重载并授权并行 B。W 内预核隔离目录按 RC3_G0 创建，umask 077，W 为已核绝对工作树路径，B 为其 .build/g0。以下命令按 N=1、2 分别前台执行，日志未覆盖：

```sh
B="$W/.build/g0"
SUITE=LateRouteClaimTests
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

- run-1 退出 1，构建完成，原夹具 65:13 Foundation 临时根与 TMPDIR 路径不等，业务建目录前失败，目标未跑，无效。仅修夹具：改用显式 TMPDIR，验证绝对、真实路径及从 #filePath 推得的 W/.build/g0/tmp，未放宽业务断言。复验最终文件用新日志号，必须提供此隔离根。
- run-2 退出 1，构建完成，1 suite / 1 test / 4 issues，仅上述目标失败。清理前打印状态，核普通单链接文件后 unlink、空目录 rmdir，无清理失败。前台均退出，无后台任务，释放 LOAD-2 B；保留 W、B 构建元数据及证据。

SHA-256：

- 测试 `32f92898a2ee0fda3e6ad4a400db638b789586ad40f40e4ec61d179aca8fb003`
- B/evidence/run-1.log `f12a1755882a1dd2276586c96c9ddd9290d4c5aab2af59df22e151cb12682e51`
- B/evidence/run-2.log `8ab17f80f40f9f18f0fdd12e67758ac7a27180543f1ec7fd549943f5b33e4b29`

仅证明指定同步替身时序，不推断实际 HAL、发生率、所有竞态或 R-13。未跑其他套件、应用、设备或真实配置。未修复；负责人可不集成该单文件即维持基线，复验需另获窗口。本报告不是产品通过。

FROZEN AS-039-DEV-002 r1 d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147
