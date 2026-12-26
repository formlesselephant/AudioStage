# AS-039-DEV-040 r1 · G1-I · T020

接收端已接通账本四态，保留旧控制器编译；离线 Release 15/15。待主会话接控制器并独立核证，不是集成验收。D 签发 F=c4fc982459b546e5b89618780cf8051b1ee1241a，W=../../active/g1/AS-039-DEV-040-r1，分支 rc3/g1-dev-040-r1，C=742b2a48eb14cef2fb2b92b8c619e788a545267b。

## 差异与宿主契约

- `VirtualReceiverManager.swift:34–78,100`：`ReceiverJournal` 复用同一个 `RouteRecoveryStore`，不自行解码或另存账本、不另定重试规则；在调用底层写之前区分接管与恢复，按方向核唯一 UID、标准 BlackHole16ch_UID 且 16 入 16 出、物理名称/输出通道与传输、当前源 ID。底层仍核可用、可设默认、UID 和源。自动 Atmos 准备、接管及恢复只允许 BuiltIn、USB、PCI、FireWire、Thunderbolt、HDMI、DisplayPort、Bluetooth、BluetoothLE；传输不可读、Unknown、Virtual、Aggregate、AirPlay、网络及其他未列类型一律不自动写。原目标不合格在恢复写前明确拒绝，默认仍为标准虚拟端时保留 `.retryable`。不把此名单用于 Stereo、一般发现、档案或外选。
- `:297,380,419–444,485–531`：启动/唤醒仍调 `recoverIfStuckOnVirtualDeviceAtLaunch()`；激活出错的回滚、`restoreRealOutputIfEngaged()` 均清监听及接管跟踪并记录 `recoveryOutcome`。失败后重复释放不重写。`hasUnresolvedRecovery` 为真时，路由匹配和物理解析关闭，阻止准备、接管和误放行；宿主在启动、失败回滚、释放和放权之后都要查该值，不能用 `!isEngaged` 代替。
- 默认输出、设备列表等相关事件在冷却判断、按默认端开音量会话/套档或重连之前先处理未决：非接管中调用一次 `recheckRecovery() -> RouteRecoveryStore.RestoreOutcome`，仍未决则停。`.pending` 等事件，已接受不重复写；`.retryable` 仅相关事件或显式重试，不能由配置或定时轮询驱动；`.needsAttention` 不推断所有权，源变化/被取代由账本禁止重放。明确用户放权才调用 `disengageWithoutRestoringDefault()`，不写默认端，`relinquishOutcome()` 失败仍阻塞。外选和系统回落不可仅凭通知区分。
- `.resolved` 只表示已无待处理租约，不证明恢复或授权当前端。紧随本次处理看 `confirmedRestoredOutput`：仅本进程接受过恢复写、随后账本解决且当前唯一 UID、物理身份和默认 ID 复核通过才有值。延迟落定跨事件保留待确认 UID，不重复写；上次进程已提交、本次没有接受写的，宁可不报确认。仅本次快照，不作后续授权。第三 UID、无账本、明确放权均不返回假成功；按新默认重新读取和核准，不能沿用旧意图。旧 `restorePhysicalOutputFromUnengagedVirtual()` 已含一次重查，和新入口二选一，勿同事件叠调。

## 反例与验证

仅 `ReceiverSafetyTests.swift` 复用 Rig，显式注入模拟默认端、监听、控制和传输，真实账本代码只用 `IsolatedFixture` 排他临时目录。核 Package 无依赖、过滤唯一、发现参数、应用入口与测试初始化/退出；未实例化应用、真实服务、HAL 或偏好。W 私有八目录，`umask 077`、单前台。三轮执行 RC3_G1 原命令如下（N 顺序 1、2、3）：

```sh
umask 077
B="$(pwd -P)/.build/g1"
SDK=$(xcrun --sdk macosx --show-sdk-path) || exit 1
FILTER=ReceiverSafetyTests N=3
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

- run-1 退出 1：未改生产代码，11 测试中 3 失败、11 条问题。第三端 fallback 被返回为已恢复；旧记录错虚拟 UID、错通道、DAC 冒名三种均实际请求写 DAC 并清账；接管延迟时旧物理仍可解析、匹配并再次做布局。正常原端对照和 8 个旧测通过。
- run-2 退出 0，14/14；run-3 退出 0，15/15。末轮将传输原值注入同一生产判定，改名 Virtual/Aggregate、不可读、Unknown、AirPlay 既不接管也不恢复写，USB 正常；另核启动正反例、迟到接管/恢复、拒绝与原 UID 换 ID 重连、第三端、源变化、明确放权失败。仅 CLT 既有搜索路径链接警告。`git diff --no-ext-diff --no-textconv --check HEAD` 通过；`git status --short -uall` 仅下列两个 M，+336/−33，未操作索引。

## 留证与边界

W 原件 SHA-256：

```text
d0da19b509f4481808297efdcfd65c196713cc5a42524510ba698be1cbe77435  Sources/AudioStage/Audio/VirtualReceiverManager.swift
29033d1d73a3c343ed715e47b14a633f2bfcdf174978f9869af5081731d36b0b  Tests/AudioStageTests/ReceiverSafetyTests.swift
eecb7d1b0e04201287dfdd446e75350dc41cb4037ed3615fcc8122818625cc15  .build/g1/evidence/run-1.log
780500cb8df54382e3a346a5ca938ce25f57d25858320ea243bdd03935aad314  .build/g1/evidence/run-2.log
2757b0f2e7aab436c7f2c330ff53d29a7adfeac55c8da60f39c19ccbf4f3faa5  .build/g1/evidence/run-3.log
```

D 仅新增本轮 STATUS.md、REPORT.md，终稿摘要随回复。未动账本、控制器、音量或待机策略；未跑其他套件、真机、服务、应用或安装。模拟不能证明实际 HAL 枚举与最终写之间原子性，也不能证明第三端是用户意图。建议主会话保留「已清账不等于已恢复」断言，重点核冷却/物理默认提前返回、回滚后配置与事件重复重查。回退：集成前不取本增量即可；若已集成由主会话按 C 对照仅撤以上两文件的本轮差异，保留其他变更及原始证据。

FROZEN AS-039-DEV-040 r1 742b2a48eb14cef2fb2b92b8c619e788a545267b
