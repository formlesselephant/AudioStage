# AS-039-DEV-035 r1 · T015 · G1-E

仅 W 交付候选，未集成、未验收。基线 C=df3b0f1c2895e60c702f42e94b25379a6882acf2，D 签发 F=0d6513373907b8dc6952f079af9903c97a805462，W=../../active/g1/AS-039-DEV-035-r1。只接受 `BlackHole16ch_UID` 且双向恰为 16；首次核验换代前已经可读、通知尚未送达的静音与降幅先向物理端收敛并验证，再播种。最终定向 8/8；不是完整回归或设备结论。

## 证据和改动

- 预登记后核固定 52a04fceac9a03a97fcd689c09006e9fb61286c7 管理器与 MirrorGenerationTests；旧测直入 activate 并用 V，不能直接当作真实链。C 的 AppController 先在约 2046 用 `hasVerifiedLevels` 决定 prepare 播种，启动图后约 2075 activate，约 533 双重 verifyVolume 夹着 finish，最后才 authorize/enable。以这个次序在内存跑管理器入口，不创控制器。红测只先分离设备访问、恢复与监听，默认仍走原 HAL、RouteRecoveryStore 和主线程回调，监听归注册表自身析构移除。红测管理器/测试 SHA-256 分别 `73ed81dd3824bff499fea0b20208a53d6bb2af12fabfde1f1793da8f4583df78`、`1618c26cd2ed404f3d3149cb4c165d1d456e60118e685bcf3b7c3c3d142579e8`。
- run-1 退出 1：已编译，1 套 6 测全部失败，44 条问题。日志 244、337、346 同名退路与 DAC 误认，94–114 写后失配，427–467 未播种零误写 DAC、延迟降幅或静音反被写回，542–794 持有后失配。run-2 退出 1：布局回读闭包丢 MainActor 的编译错误，明确隔离修正，不计红灯。run-3 退出 0：7/7。再核同 UID 重连、真实零、同路重建与激活前布局，run-4 退出 0，日志 20–38 仅 ReceiverSafetyTests，8/8；保留 CLT 两个不存在的 ld search path 警告。
- 管理器 195–238、431 起：已播种额外记实际浮点值（含 0），未播种为 nil；没有基线的初始标量不写 DAC。摘监听后先处理明确静音与低于已播种值的降幅，用现有 `apply(reductionsOnly:)` 和 `protect` 回读，不提高 DAC、不解静音。已存在但读不到的静音、请求静音而物理端不能确认、镜像失败或身份未知，均不得通过首次核验。无静音属性且无请求的 DAC 有正控。旧代先失效，新代仍可正常镜像；重连换 ID 不能继承旧监听。
- 管理器 247 起：`isCurrentReceiver(_:)` 点查标准 UID 和输入输出，不枚举；同名 BlackHole 仅排除出物理端，不提供接管资格。339、375 起：写布局前查路由、身份、能力，之后回读 12 个指定标签与 4 个 unused、时钟及身份；激活前复核布局，账本成功后核默认 ID 和两端、监听。未引入新 unchecked、实时处理或第三方依赖。

## 复现与冻结

核 Package、测试发现与唯一过滤、显式内存注入和析构；没有用户文件、真实偏好、服务、HAL 调用、应用启动、AU 或后台任务。W 下 `umask 077` 排他创建私有构建树，G1-E 指名开放后每次前台按下列命令，N=1..4 不覆盖，最后 N=4：

```sh
umask 077
B="$(pwd -P)/.build/g1"; SDK=$(xcrun --sdk macosx --show-sdk-path); FILTER=ReceiverSafetyTests; N=4; set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

`GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 通过；`git status --short -uall` 仅下列 M、??。D 仅本人 r1/STATUS.md 与 REPORT.md，报告摘要另固定在 STATUS。W SHA-256：

```text
d53f75db08ae87c8586ebeaad246f4fe59260a53e03ef68f9cc2205fcb825d2a  M Sources/AudioStage/Audio/VirtualReceiverManager.swift
fd6a812fb47dc4b19b853fb7e2a58f43e8bd8779adff04a64c72f68e0234dbbd  ?? Tests/AudioStageTests/ReceiverSafetyTests.swift
89ad9e3828b35937de0ca4763cba1302a10c7612076d26dc2b3750bc39de1ce7  .build/g1/evidence/run-1.log
6d1b4485abdab67d91cd3822211c96542dd3a9a254da17cabaa26d47de953ea4  .build/g1/evidence/run-2.log
d49b410d3a7674ea1762cdf6264f2e8e7c1938abf5d0dcd98d187c89eb467915  .build/g1/evidence/run-3.log
4f3df1379913497de283a3e2241c0c9e51bdc674da0581f45267d5a07683fa2a  .build/g1/evidence/run-4.log
```

## 主会话接入与局限

1. 在 AppController.prepareAtmosClock 的 stillCurrent 守卫加 `virtualReceiver.isCurrentReceiver(receiver)`，保留版本、会话、默认和实际物理端检查。未写控制器/时钟。031 接入核 ReceiverRecovery 仍用 C 的 `activate(physical:virtual:) throws`、`restore() -> Bool`、`relinquish()`；若结果变更须对接明确成功与待恢复，不把不确定写当成功；账本内部目标重解析、恢复权限和最终写前校验不由外层点查替代。
2. 033 负责无基线时首次静音通知直接 apply 并核实；本改动只阻止未播种标量误写，不拦 mute，且在 finish 补偿未送达状态。合并后复验首次静音、失败重试、授权门控、同一 UID 重连和账本失败路径。保留“同名排除不等于允许接管”及覆盖真实 prepare 次序的用例。
3. 未跑其他测试、真机或集成。布局能力和标签回读、监听注册的系统实现只编译，未知或非显式布局会拒绝，应在后续获准环境确认标准驱动行为。点查不是原子事务，不能证明检查与 HAL 操作间没有再次换代；未模拟真实驱动时序或全部量化档位。未提交或清理；回退由主会话不采纳本增量或在集成树成对撤销两文件回 C，保留本树和日志。

FROZEN AS-039-DEV-035 r1 df3b0f1c2895e60c702f42e94b25379a6882acf2
