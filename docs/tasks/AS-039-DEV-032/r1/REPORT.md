# AS-039-DEV-032 r1 · G1-B · T012

**结论：存储层修复已在 W 通过指定 Release 回归，交主会话独立核证；不是宿主验收。** 旧全局 EQ 不含 UID，首次正常升级与 A 首次迁移未落盘后 B 重开无法区分。按主会话转达的用户决定「保留原件，暂不自动套用」，不凭首次读写推断归属，不增键、格式、分配 API 或 UI。

## 基线与差异

D `development/v3.9.0` 签发 F `b9f3d4d0729a35c8824955feea05fc3e737c9e73`；W `../../active/g1/AS-039-DEV-032-r1`，inode 51369998，`rc3/g1-dev-032-r1`，C `df3b0f1c2895e60c702f42e94b25379a6882acf2`。仅 W 下列四件，无 Git 写操作。回退：未集成时不采入四件，仍用 C；集成后由主会话按实际集成点连同依赖新接口的消费端一起回退，保留证据，不重置用户数据。

- PreferencesStore：保留原默认初始化与 UserDefaults，显式 StoreValues 仅作注入。整表解码验证；缺表可新建，坏表、错类型或可观察读失败拒写。更新按原 JSON 成员合并，保留同 UID 和相邻 UID 的扩展字段，清除置 nil 的旧可选值；写后核回读。历史 knownDeviceUIDs 取键处保留旧行为，不改音量保护。
- AUStateStore：按原文件名/目录、二进制 plist 及旧键，区分不存在、非正常节点/读错、坏 plist、未归属。已存设备副本优先；旧完成标记为真时新设备不继承全局。无完成标记、无本设备副本且有有效全局时返回 unresolved，重开、直存和换设备均不转领。全局读无持久副作用。设备保存不清旧全局键；显式全局写原子落盘并回读，仅当副本字节与旧键一致才清该键。写设备后无遗留全局才补完成标记，不因更新已有独立副本掩盖未决全局。错误/未决读锁定当前 store 的该目标，保存时探查不能解锁；必须显式重读成功或确认缺失。写入失败可重试。

## 对照与复验

先预登记再核授权历史。红测时两源等同 `d712972e92f5f924293ccf4dd699e929d9fd6b46` 相应 blob（相对 C 只加已核等价注入），IsolatedFixture 同其 `bf6c7d3d5ea89871dcda0a8cd4d89dbb01399d86`；红测 ProfileIntegrityTests SHA-256 `7f9992ba8e39c13b74cc241710326335523ae177070d822f0f7c7d0091b3b61a`。核 Package 无外部依赖、发现参数为字面量、应用 @main 不在测试入口，suite 偏好在未选中测试体内。仅 MemoryValues + 自有排他合成目录，故障用阻挡文件、chmod、异型数据或拒绝读写，清理核根身份；无真实偏好、服务、音频或设备。

- run-1 exit 1：编译成功，1 suite、5 测试、展开 10 例，24 issues。坏表被改写、邻项/扩展丢失；全局及设备写失败删除唯一旧键；两种目标暂读错后恢复权限直接保存，重读标签从 saved 变为 factory，异型根也被替换；未归属全局被套用并置完成。对照见日志，非编译错误。
- run-2 exit 0：1 suite、9/9 测试、展开 14/14 例；保留红测断言，增加结果类型、写入/标记失败与恢复、精确全局副本、独立设备副本与重开检查。编译含现行消费者。两轮均有 CLT 链接搜索目录不存在的警告，未妨碍构建及测试。`GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 无输出，`git status --short -uall` 仅下列两 M 两 ??。

W 单前台实跑，N=1、2 依次，`set -C` 不覆盖，退出码见上：

```sh
umask 077
B="$(pwd -P)/.build/g1"
SDK=$(xcrun --sdk macosx --show-sdk-path) || exit 1
FILTER=ProfileIntegrityTests
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
rc=$?; echo "run-$N exit=$rc"; exit "$rc"
```

## 宿主接入和边界

`StoreRead<Value>`：`.value(Value)`、`.missing`、`.invalid`、`.failed`、`.unresolved`。仅 missing 可走缺省；后面三种不能作为空档、工厂态或保存授权。`PreferencesStore.readDeviceProfiles()` 整表、`readDeviceProfile(for:)` 单 UID；`AUStateStore.readState(forPluginID:deviceUID:)` 返回字典结果。`saveDeviceProfile(_:for:)`、`saveState(_:forPluginID:deviceUID:)` 为 `@discardableResult -> Bool`，false 包含写后校验/标记失败，不保证完全未写，须保留待存意图并核验。原可选读取保留兼容，不能用于判断是否允许新建。

- AppController `applyDeviceProfileIfNeeded` / `persistCurrentDeviceProfile` 必须消费单 UID 读写结果，禁止把坏表当作新设备继承当前设置。AUPluginManager `restoreState` / `saveCurrentStateNow`（含延迟保存、切换、卸载）须锁定已解析的非空 UID 与正确插件实例；nil 或空串均为显式全局，不可在设备上下文缺失时读写，不自动保存全局。读坏、失败或未决时阻止未校准处理、显示未决，允许明确 None；重读后须确实应用才可保存。此二处不属本轮写集。
- 仅存储层过滤回归，不含宿主串接、全量、真机或安装。内存替身能观测类型错误、读不一致及拒写；真实 UserDefaults 无错误通道，不能证明双重不可见与真缺失可区分或写回持久化到磁盘。JSON 保留对象成员而非原排版；不保证重复键或任意精度数字无损。路径检查不是防并发替换的事务；未改既有文件名映射。未决归属不靠内存或标记猜测，不实现手动分配。

## W SHA-256

```text
be13fe6e8c2d5b26f8dec42f4b3634be812d4968e4c188c5c0bd1f9c1240d41e  Sources/AudioStage/AU/AUStateStore.swift
e136c890bfda8f7f2893b2ff7f2ec672f1463afc196b06523bbb533e1148f07d  Sources/AudioStage/Persistence/PreferencesStore.swift
fb9670fb34f94fb1d6121d61ec080c6347116ea04e4149f40bd77a0efc5a845c  Tests/AudioStageTests/IsolatedFixture.swift
51bfd26dc70c75ac7059e9a8c6e3fe005c1024ae45f6170b13d8620c507f171e  Tests/AudioStageTests/ProfileIntegrityTests.swift
aec275ec8b54a9b01a21ca1c1493ca1c2794e98974685946f0ee6fe713c9df9a  .build/g1/evidence/run-1.log
3ae2160a1bd1f45b342497cd3d07afb1ad43a189abd359d51f0c4ed85ae0378e  .build/g1/evidence/run-2.log
```

FROZEN AS-039-DEV-032 r1 df3b0f1c2895e60c702f42e94b25379a6882acf2
