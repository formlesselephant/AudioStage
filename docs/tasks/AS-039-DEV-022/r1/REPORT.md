# AS-039-DEV-022 r1 · P02 恢复写终态

D HEAD `56fcd575e103cd5c53a2516b9541ee4bb47ae4af`，F `063e22daaff423bde47648aa4f9fa47ea3e24598` 至 D HEAD、索引、工作区六项无差异。W `active/g0e/AS-039-DEV-022-r1`，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`，合同树及 fixture 匹配。仅新增 `Tests/AudioStageTests/RestoreSettlementTests.swift`；未改 Sources。预注册后仅查两份指定参考的匹配行，未运行历史测试。

## E3 · 本轮合成

run-1 退出 1，首错本人测试 129、144 行闭包内 continue 不合法，未运行；仅改为 return，保留原日志。run-2 构建成功，退出 1，日志 93–94 唯一命中 RestoreSettlementTests.settlement()。7 景 × 2 独立目录、端口、真实 activate 建账，14/14 到达，40 次 restore 每次重建。10 份无失败，4 份各 1 条失败；控制失败、夹具异常、过滤落空、执行未到达均 0（不计首次编译）。请求编号取事件序号，受理绑定同票，实际落定独立递增，读取不驱动落定。日志序号起点大于终点表示无 IO；累计请求/受理含一次激活。

- 95–122：同步成功 2/2 写后新读 P 才清账；缺目标 2/2 发请求但假端拒绝，无受理或落定，重现重试成功（预期“不写”指不成功写入）。落定 P 后读抛错 2/2 返回 false；延迟未确认读 V 返回 false，重试前已落定 2/2 只读 P。均保留未确认时的原 UUID、P/V、restoring，完成后再调无 IO。外选 X 不交付旧票的对照 2/2 保持 X，无追加写。
- 123–138：首个行为失败日志 127、再现 135，测试 L142。2/2 受理 #6 后读 V，外选 X，重建读 X 返回 true 删账，再调无 IO；显式交付旧 #6 后实际 P。**不是 Store 在 X 上再发写**。这是允许迟到交付时外选保持判据的条件反例，终态变化来自模型的交付规则，不证明真实 HAL 能这样排序。
- 139–152：测试 L128，2/2 三次调用均 false、V、同账仍在，但真实 Store 三次发写，假端均受理，票 6/9/12 未决。违反本轮探索的单在途判据；该上限不是已知 HAL 合同。仅三次外部调用，不是内部循环或永久失响应的证据。

## E2 · C 的边界与交接

Audio/RouteRecoveryStore.swift:4–19、78–92 只有读地址与条件写，恢复时 V 且非 preparing 即保存 restoring 再写；新读不符或抛错返回 false。非 V 或无账返回 true 不能证明旧写已排空。地址 V 无法区分未送达与仍在途，X 也不证明旧请求失效。VirtualReceiverManager.swift:227–236、280–284、294–299 启动与激活失败路径忽略 Bool，解除时调用后清 engagement；未接管恢复路径另读非虚拟设备。未运行 Manager。后续判据：未决时上层须能停止追加写和接管，明确有限重试与退出责任；尊重外选，不把弃权当作物理恢复确认或迟到屏障。不纠正有效 Atmos。未测真实设备、睡眠、本人手选 BlackHole、系统合并/取消、重启进程；无生产方案或放行结论。

## LOAD-2 B · W 内实际命令与证据

两次分别 N=1、2，单前台，隔离目录按合同排他创建。

```sh
umask 077
FILTER=RestoreSettlementTests
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

SHA-256（W 相对路径）：
- `Tests/AudioStageTests/RestoreSettlementTests.swift` a8aa14628f06f25f1039dc21fdb34dd00c827efe1e6bd6ce868f9d0de7522da3
- `.build/g0e/evidence/run-1.log` 4e15f1a85bf0e583273a9c5f60fce6102c6e43ae4c336a7dc9d0c9422348113d
- `.build/g0e/evidence/run-2.log` 7e07ca730f01368fcea3cf4e139dea9f11b85921613523547acc17bddbcea9aa

W `git --no-optional-locks diff --check HEAD` 退出 0，status -sb -uall 仅新增测试，另查新增无尾空白。D 仅本人 r1 状态与报告。回退即不纳入新增测试，W 和证据留存，未提交、未清理。

FROZEN AS-039-DEV-022 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46
