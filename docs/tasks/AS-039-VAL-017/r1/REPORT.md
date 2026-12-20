# AS-039-VAL-017 r1 · P02

D development/v3.9.0 `56b5d7174ddad049e2f6c029f19ff8ced97cc611`，自 e20380ba0af4639cad146b61fefceabc808af235 限定集无变化。W AudioStage-g0d-val-017，rc3/g0d-val-017，C `5307383229bbbc3b95c3692e8779bdbce7ad30e3`，共库、Sources/Tests/模板符合合同。STATUS 预注册先于被审文件与增量；已知 BRIEF 提示，不是第三方认证。入口核验偏差：首次误用普通 tail 只见路线图页脚，两个只读 Git 身份查询未带 --no-optional-locks；登记前按规定重核。测试发现仅核套件名和注册元数据，无外包，未运行原套件。

## E3 真入口 · 必修

合成 A 原端、V 虚端、X 外选；Port 读取不推进，只有 settle 推进异步写。显式 URL、私有根先验检查、IsolatedFixture 独立目录，未构造系统访问器或 Manager。对应 VirtualReceiverManager.swift:281–284 启动失败即 restore、228 启动重试顺序，非 Manager 实跑。

- cleanupFirst **2/2 复现**。AV 唯一受理，回读 A 抛 Virtual output not confirmed，requested 身份有效。未落定 restore 即 true、原记录不再匹配（首错新文件:92）；落定 V 重建仍 true，未请求 VA，复调仍 V，无记录（:123、127）。全程只读 A,A,A，无拒绝。E2 RouteRecoveryStore.restore 见非 V 直接删除，之后无记录直接 true。须避免把尚无终态的请求当作已解除；仅多读不能保证。不是三个独立根因。
- 反证：sync 2/2 engaged 后 VA 成功；missing、settledFirst 各 2/2，分别从 engaged、requested 在 V 上遇缺端，首次 VA 被拒，restoring 同 UUID 同端点，返回后重建 VA 成功。均最终 A，删记录，重复无新增写。release 2/2 在 X 放权后再选 V 保留 V；external 2/2 requested 落定后换 X，恢复保留 X。均仅 AV、无残留。故非所有延迟都失败。六场景 12 份初态中 10 符合、2 失败。
- 同一合成 requested JSON + V，标作迟到或手选各 2 份，4/4 都 VA、清空、再调不写。标签不输入 Store，只证明观测等价，不证明实际发生手选。A 上永久未送达和将迟到也有相同有限前缀。补证：需事务关联完成/取消屏障、外选来源或明确放权事件及重启持久性；不能用无限保留或无条件抢回代替。

## E3 替身与 E2 被审断言分界

challengeReceipts 两套新初态均通过，直接构造回执，不改原件，不代表被审套件运行。以下行号指 C 的 LateRouteClaimTests.swift，相对 9ad70096f51a8edabf06d07e3de7e7f10b29bd45 的增量静态审查：

|挑战|本人替身 E3|被审断言 E2 与裁定|
|---|---|---|
|虚假完成|未落定 true 或仍 V 报完成均拒绝|新增 92、104、111–118 能抓假激活、早结及无回写；116 的 reads.last 若两次恢复均跳过读取可沿用旧 P，缺本次读证据，需比较写后读序列|
|持有无效记录|同端点替换 UUID 被拒|11、59–68、104、111 校验枚举、端点和连续性，116–118 验实际能力。仅旧 233–235 同号非 preparing 即可，不能证明可用；初始 UUID 未独立绑定写入|
|多读一次|多取 A 后仍 queued，正确回执仍通过|39–42 旧模型第二读触发落定，额外读可绕过时序；89、99–107 新模型不随读推进，额外读本身可接受，靠再读后早删仍被抓|
|无限未决|稳定 V 四次未完成均不算恢复，VA 后才通过|旧 231–235 两次 false 同号可过；新增 113–121 在原端已回时拒绝继续拖延。0/1/3 次后必送达，不覆盖永不送达，需终态合同与有界进展证据|
|覆盖明确外选|保持 X 通过，额外 XA 被拒|137–142 放权后 V、162–167 engaged 外选 T 拒绝额外请求；缺 requested 直接外选分支，本轮 external 补正控。无来源同 V 不可判定|

可接受增量作为隔离反例，不作完整所有权证明。未测系统设备、时间分布、真实崩溃或多写者。

## 执行与冻结

W 下 umask 077，合同唯一命令，N 分别为 1、2；ENV_BIN、SYSTEM_PATH、SWIFT_BIN、TESTING_PLUGIN 依次代记 RC3_G0D_RULES.md 唯一命令的 env、PATH、swift、plugin-path 原值：

```sh
W=$(pwd -P); B="$W/.build/g0d"; SDK=$(xcrun --sdk macosx --show-sdk-path); SUITE=IndependentClaimValidationTests
"$ENV_BIN" -i PATH="$SYSTEM_PATH" HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" "$SWIFT_BIN" test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" -Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGIN" -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

run-1 退出 1，首错新文件:156 局部函数非主 actor，未运行；仅给三个局部判断加 @MainActor，未改断言。run-2 退出 1，1 suite、3 tests 中 2 通过，recovery 6 issues，18/18 END。前台结束，无后台，LOAD-2 D 释放。W 保留，diff --check HEAD 通过、tracked 零差异，仅下列新测试未跟踪；回退不采纳该文件即可，未暂存、提交或清理。

SHA-256：
- Tests/AudioStageTests/IndependentClaimValidationTests.swift `81d8462567e1b6f8160f5feab02bcded6aeea80636b3e37f27569de53ca40f9e`
- .build/g0d/evidence/run-1.log `86879dfc80a7b95e9ce44b56ef874cc959fd9916f798a148d22b74ba99fbde5c`
- .build/g0d/evidence/run-2.log `5191595fa366f3599a5497b2bfe706ac4a76f76bb5e284babf703689f5870a53`

FROZEN AS-039-VAL-017 r1 5307383229bbbc3b95c3692e8779bdbce7ad30e3
