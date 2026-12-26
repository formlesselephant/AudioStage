# AS-039-DEV-038 r1 · T018 · G1-G

P03 AU 宿主改动已备审。W `../../active/g1/AS-039-DEV-038-r1`，C=`56706a176a91a5c4a7597b2b9003424bc9cf5a24`，D 签发 F=`a1d332d719861a64dfe4bd4e1a4f8012d42155e0`。只改两份 W 源码/测试，不改盘上格式、插件选择策略或控制器。不是整机验收。

## 对照与结果

- C 的 `loadState` 只取 `storedValue`；宿主将所有 nil 当工厂初态，提前清掉待恢复并忽略保存结果。先等价抽出生产读写决策，以内存替身返回 `.unresolved` 且允许写，隔离宿主责任。run-1 退出 1：1 测 4 处失败，恢复报成功、应用工厂值、保存报成功、向 A 尝试写 level 0；不是声称真实存储层放行。红测时宿主/测试 SHA-256 分别为 `78fb03ac71ec41d92c528361ec2688a78f7fea7fe64d629c32d5628bc1caa472`、`55b28b90965c7ee7512a5215debb19b2059edb2a579e6f46f4a3e41a1951f3b4`。
- `AUPluginManager.swift:80` 生产 `AUStateOwnership` 只允许已知 UID + `.value` 或 `.missing` 配本实例干净快照后保存。读异常不授予归属；重读成功才解锁。UID、卸载、失效和重配换代，异步载入与观察器回调绑定代号，延迟保存也使用原代号。写失败保留原 UID 与实例供重试。
- run-2 退出 0，5/5。补核嵌套可变字节快照、延迟保存传原代号后 run-3 退出 0，唯一套件 6/6：未决、未知 UID、坏读/失败重读、工厂快照、缺失与跨设备/同名实例旧回调、写失败/重试和通知去重。原负控只调整归属传参，四项断言保留。均仅 CLT 缺省搜索路径链接警告；`GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 通过，`git status --short -uall` 仅下列 M、??。
- 三次均在 W 按 RC3_G1 原命令，`umask 077; B="$(pwd -P)/.build/g1"; SDK=$(xcrun --sdk macosx --show-sdk-path); FILTER=AUStateOwnershipTests; set -C`，N=1、2、3 各一次，前台：

```sh
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

## 主会话接入边界

1. 仅 UI 订阅 `onStateError: (String?) -> Void`，只在变化时发送，nil 清除此类提示；`stateError: String?` 可重取。英文见 `AUStateIssue`，例如 `Previous Audio Unit settings have no known device. Choose None to continue.` 与 `Could not save Audio Unit settings. Reconnect to retry.` 不在回调里改路由。
2. 改 UID、替换实例、卸载或选 None 前先 `saveCurrentStateNow() -> Bool`。无实例 true；待恢复 false 不写且 `hasUnsavedState == false`；有归属但无法取得快照或写失败 false 且 `hasUnsavedState == true`，此时不得推进控制器目标、不得把旧块供新目标 Wet，保留原实例/UID 再调保存重试。`setActiveDeviceUID`、`unloadInstanceKeepingSelection`、`selectNonePlugin` 均返回 Bool，须检查；读失败/未决仍能明确 None，已拆块后可 `selectNonePlugin(saveCurrent: false)`。
3. 仅停机时 `applyPendingDeviceStateIfNeeded() -> Bool`，false 不供 Wet，有实例原 UID 重调可重读；无实例加载失败要再调 `loadPlugin`。`updateSampleRate` 自含待恢复检查，可直接用；两者抛错不挂块。异步挂块还须由控制器核目标 UID、实例和路由时效，旧实例仍在不代表已校准。控制器现有忽略返回值处由主会话串接。
4. 未执行真实 AU、观察器、定时等待、插件失效、用户偏好、磁盘集成、应用/音频服务或全量回归。测试覆盖生产状态决策与代号门禁，非真实插件对 `fullState` 赋值的验真；无干净快照且缺失时保守阻断。活实例重试不承诺跨崩溃/退出保留。主会话需独立复核写集与控制器交界。回退为不纳入该增量，沿用 C 宿主且不带新增测试，原件与日志仍留 W，无 Git 写入。

## W 最终 SHA-256

```text
b6e20c1df17e0150dcc1d3866099ede13f915e0409d8163c77733370ae942c0a  Sources/AudioStage/AU/AUPluginManager.swift (M)
19d6d29405f55eea9e2761ca662a0e0daa7c308a86d8ecadc9f7f3cccafc88e1  Tests/AudioStageTests/AUStateOwnershipTests.swift (??)
cc7a6877fa93a460ce3da324e24d59aa7d736e9cae07c1ea8b147b0b69e062bc  .build/g1/evidence/run-1.log
4d09993d797dbc0acda6b3361e2a9979c0e133a42af97d7da364af01f0804695  .build/g1/evidence/run-2.log
570cc4906692f6d1ef7bcfac49fcc36e02ddff3639a46079212322f0ce5293c6  .build/g1/evidence/run-3.log
```

FROZEN AS-039-DEV-038 r1 56706a176a91a5c4a7597b2b9003424bc9cf5a24
