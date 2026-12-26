# AS-039-DEV-031 r1 · T011 G1-A · P02

**结论**：隔离树修复接管受理后早清账、恢复受理后重复写两条路径；新过滤回归 7/7。仅提交核证，不是集成通过。旧夹具两处预期与迟到不可兼容，已向 AS-LEAD-01 核对，留集成侧处理。

## 准入与差异

D development/v3.9.0 F=b9f3d4d0729a35c8824955feea05fc3e737c9e73，四份 F/index/工作树一致。W `../../active/g1/AS-039-DEV-031-r1` rc3/g1-dev-031-r1 inode 51369423，C=df3b0f1c2895e60c702f42e94b25379a6882acf2，Package.swift/Sources/Tests 同 0a0d070；共库、本人 0700、初检无链接、含忽略项干净、无 .build。先登记，再查历史 LateRouteClaimTests 源码，未运行该历史测试。

- 保留四阶段与交易 UUID，新增可选 attempt。接管受理后 requested 仍读原端只等待，不能覆盖交易；直到新读同一虚拟 UID 才可按本任务的非手选 BlackHole 前提恢复原 UID。preparing 不授权；恢复前先记 restoring、清空尝试结果，再区分明确拒绝与已受理并落盘，写后新读。旧档无该字段仍可读；中断或旧 restoring 仍见虚拟端不推定失败，不重写。已受理看到第三端时记 superseded，阻止日后重抢。
- SystemDefaultOutput 在原有 UID 检查外，要求目标存活且能作默认输出，并在写前复核来源；找不到不选替代。生产路径、主 Actor、调用签名不改，未增加后台任务。
- W `GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 退出 0；`git status --short -uall` 仅 M 下列源码和 ?? 新增测试。D 仅本轮 STATUS、REPORT；W 缓存、日志原地保留，未操作索引或提交。回退：集成前排除这对变更即 C，集成后由主会话按独立增量撤回两文件；勿清理现场或删运行账本，旧程序不理解新 attempt，不能据此保证回退后自动重试安全。

## 先红后绿

仅 W 过滤 RouteLeaseTests，显式假输出、显式 AUDIOSTAGE_TEST_TMP，验证真实私有 0700 根并每例排他 mkdir，退出只清理自己的合成子目录。发现核查：Package 无外部依赖，过滤唯一，其他套件参数常量，偏好及 AppKit 入口不在所选测试或其初始化、退出路径；不调用应用 main、真实 HAL 或观察器。

1. run-1.log，exit 1：C + 首版新增测试 4 例，2 例失败、9 个 issue。受理接管仍见 P 后记录消失，迟到 V 后无恢复；受理恢复后重开检查三次，实际目标序列 `[V,P,P,P,P]` 而非 `[V,P]`。拒绝后重试和无权写对照通过。首版测试 SHA-256 `59939eff6bbf0e1df2a0693bd2b4c1dff6f73f2b01c767fd5289f1d89b4b112e`，C 源码 `bd81baf798ff241d617fae17b1413ea205298be3c6e2a4edb03bc958a3c82cb8`。
2. run-2.log，exit 0：修复并增补结果断言、写后读失败、第三端与旧档，1 套件 7/7。两次均构建成功，CLT 链接搜索路径警告；非性能测试。以下命令在 W 单前台执行，N 分别 1、2，B 下目录事先按合同排他创建。

```sh
umask 077
B="$(pwd -P)/.build/g1"; SDK=$(xcrun --sdk macosx --show-sdk-path) || exit
FILTER=RouteLeaseTests; N=2; set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

W SHA-256：

```text
ef86ac971446a317c557140e3209fcdb3c7326e7c8063078df411f2c45ea9bed  Sources/AudioStage/Audio/RouteRecoveryStore.swift
1fef88aae6c714c49adfb2e1d66bfe23e37a00aea2bd15cb97df600e41a60de7  Tests/AudioStageTests/RouteLeaseTests.swift
547ef8e6b289c49d96cb9a79f767bdfcb6f6c71920fba861e5c7fe8e28f30eae  .build/g1/evidence/run-1.log
0635569334055a8fce2046c3f1b43bf47644ef18e93641828bd670801f73ab4d  .build/g1/evidence/run-2.log
```

## 管理器接入与边界

- `restore()` 仅 `.resolved` 为 true，兼容旧调用。VirtualReceiverManager 的启动恢复、激活失败、解除、未接管虚拟端重查应传递 `restoreOutcome() -> RouteRecoveryStore.RestoreOutcome`，不要忽略返回值后无条件重启。`.resolved` 仅无待办，仍要新读并核对实际物理输出；`.pending` 只待路由事件重查，不循环、不以超时当拒绝，长期不落定停并提示；`.retryable` 仅明确拒绝后，原端重现或明确重试才再调用；`.needsAttention` 停自动接管并提示，读故障恢复可再核，不把未知写当失败重放。外选有明确意图时，即使不在 engaged 也调 `relinquish()`；未确认第三端不猜来源，用户明确选定后再放权。
- C 旧 `RouteRecoveryTests.failedReadbackDoesNotCommit`、`restartRestoresOnlyOriginalDevice` 的 ignoreWrite 正常返回，分别要求清账、再写，与迟到同观测；未改、未执行，预计原样不通过。集成侧应单列明确 throw 及成功重试，保留正常返回未落定对照，并提供上述显式临时根。未跑全量、管理器跨模块、实际 HAL、真机、安装或应用。假输出不能证明硬件落定、UID 读写原子性或排除无事件的外部并发改路；拒绝依赖 change 抛错确为未受理，放权删档仍为既有尽力机制，未注入磁盘故障。

FROZEN AS-039-DEV-031 r1 df3b0f1c2895e60c702f42e94b25379a6882acf2
