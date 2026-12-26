# AS-039-DEV-039 r1 · T019 · G1-H

**提交非验收。** W `../../active/g1/AS-039-DEV-039-r1`，`rc3/g1-dev-039-r1`，C `d34126aa84b8e052eaf806021ab257ed46ed6b02`。仅 P05 两处生产文件和一份新增离线测试。C 同 UID 重授权实红；最终 Release 7/7。请主会话接回控制器，独立核交界、保存失败和集成回归。

## 接入及边界

- `AppController.swift:408–461`：手动 Output Gain 先要确定活动 UID、当前物理输出、所属会话及 `matchesRoute`，不借回退档。自动入口还要首信号授权完成、未阻止、无插件错误。仅在同一次 MainActor 处理内用实时 `liveGainTarget()` 调用决策并将非 nil 结果交 `commitOutputGainDB`，中间不能挂起、缓存或转派。`persistCurrentDeviceProfile()` 的实现和实际保存结果处理未动，后者由主会话接续。不是其他档案/AU 写入口的修复。
- `AudioPipelineCoordinator.swift:97–187`：`gainTarget` 核对 running、实际运行、非旁路/故障/活动折叠降级、UID、已授会话，带回图修订和增益。`beginMatch` 以 `MatchWindow` 实例区分同值重开，timer 弱持窗；旧取消直接返回，醒来先核身份，`finishMatch` 再核身份和目标，仅当前窗可关窗；UI 由窗口是否存在派生。`setOnAutoClipGuardRequested` 取代无票回调，`guardedGainDB` 同步按原票 `consumePendingAutoClipTrimDB(for:)`，即使目标无效也退休该票，不抢新票。原 3500 ms、峰值余量、步进及 RT 冷却未调。
- 失效边界：`invalidateGainIntent()` 同时撤窗和撤发布；重挂和授权成功、活动档变化、旁路、手改含同值、渲染故障/恢复通知、图停止及湿链变更均设防。`gainTransition` 只封增益，强制重连提交即封，实际重连用现有 ticket 接手，只由仍持票者清除，取消路线时清空；两端赋值都撤发布。`runSerialized(mutatingWetChain: true)` 仅 AU/BRIR 平滑更新用，旧图退出不撤新图。没有更改待机、路由选择、存储或 RT；后接调用者若增加切档/切图路径，须同样覆盖失效与再启用两端。

## 对照、验证、限制

- 已按 STATUS 预登记后才核历史 `dc884384…` 两个获准对象；未引入旧框架。C `AppController.swift:418–459` 无票跨 Task、取消无条件关共用窗、正常醒来用当时偏好；C coordinator 重新授权未清已发布结果。
- `run-1.log` exit 1：仅新增测试（当时 SHA-256 `daa14e10489acfb48e6144a1df9ff70d84d63e37f9e68e2161b4e8802b3260bc`），1 测 2 处实败。同图 A 会话 2 → 4，旧 Match 仍取到 delta −0.39889628 dB，旧 Guard 仍取到 3.5218253 dB。最终测试改为直接读同一离线 renderer 替代已撤的无身份转发方法，保留原 nil / 0 断言。
- `run-2.log` exit 0，6/6；随后将过渡双端失效收进生产 `gainTransition` 并改测该属性，封湿链平滑更新，新增插件失效边界。`run-3.log` exit 0，1 suite 7/7：另含旧醒来不能关新窗、有效 Match 精确输出、缺档/错档/异会话/增益变化拒绝、同值手改/旁路/重连、只降一次、96 kHz × 512 冷却 112 块未发第 113 块可发、旧票及过渡票拒绝。CLT 两项 ld 搜索路径警告，未阻断。
- 发现仅此一套，Swift Testing，包无外部依赖；未走应用 main。显式假 PipelineHardware、offlineDryRenderer、合成 UID 和内存 PCM，测试退出 defer 停假图并核 drain；无事件监听器、真实 AppController、用户偏好、服务、设备、AU 或放音。测试断言为真实提交决策点返回目标值或 nil，不是持久化调用计数；未实跑定时器/菜单、HAL 读回、真实插件故障或异步事件合流。渲染状态通知保守撤销合并期间的发布。未跑其他过滤器、全量或真机。
- 三轮同一 G1-H，W 内 umask 077、八目录 0700、单前台。命令如下（N 依次 1、2、3）：

```sh
umask 077
B="$(pwd -P)/.build/g1"
SDK=$(xcrun --sdk macosx --show-sdk-path)
FILTER=GainIntentTests
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

`GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 通过，`git status --short -uall` 仅下表 M/M/??，新增测试另核无行尾空格。未写 Git；回退为主会话不纳入这三份增量，保留 C 与原始证据。W SHA-256：

```text
683c5cfc850939bcf18bae1b4a96378d88e3b2f3721faa59acbbceb837775fb8  Sources/AudioStage/App/AppController.swift
cbdeea886697c00aef1a00734c5aacc7e57a5952720ab8398dcc42904ec98f2c  Sources/AudioStage/Audio/AudioPipelineCoordinator.swift
7c08f9adcb37db8f3fe8d6d99b543bbd880454e1cab63707938409e62d4c7341  Tests/AudioStageTests/GainIntentTests.swift
eccbb2be19337a7737e3600897de0776f3e2b1adb5eec52f520b9f07fa480e64  .build/g1/evidence/run-1.log
3e1aaf3292384687ab0a81030ab0eccec172adcfd9f0859224c183bfc4989080  .build/g1/evidence/run-2.log
b672092a258fe0799c99d7459f72b5735d04e3a5b7f2e6a8d1c20721ea33d0b5  .build/g1/evidence/run-3.log
```

FROZEN AS-039-DEV-039 r1 d34126aa84b8e052eaf806021ab257ed46ed6b02
