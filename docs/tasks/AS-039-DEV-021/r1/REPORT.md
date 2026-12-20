# AS-039-DEV-021 r1 · P05 增益提交

E3：真实宿主决策在合成输入下复现三类反例。14 条 × 2 独立初态，12/28 符合预期，16/28 不符；两份逐场景一致。50 条 issue 是重复检查，不是 50 个缺陷。未修业务，不作验收。

## 基线与接点 E2

D HEAD 56fcd575e103cd5c53a2516b9541ee4bb47ae4af，F 063e22daaff423bde47648aa4f9fa47ea3e24598，点名六项 HEAD、索引、工作区无差异。W active/g0e/AS-039-DEV-021-r1，rc3/g0e-dev-021-r1，C dc884384c22a3229ed7aea252eb7f07aa6d8816b，根树 b3401e635260261e4f18f88f9e0835782a6e59d5。共库、分支、初态、指定树与原草案/夹具指纹符合合同。

Controller C:404–462 → W:404–506。GainCommitHost 只转接 MainActor 字段和端点；原入口 131/206/209 及测试 Host 共用 selectOutputGainDB、handleAutoClipGuardTriggered、matchDryLevel(wait:)。默认仍 Task.sleep，弱 self 跨等待，取消 catch 原样操作共享测量；仍按偏好→线性目标→保存→UI 同步提交。后续写者保留这三个入口、原任务与匹配字段，注意类在此处分段为同文件 extension；点名待机差异只在原 1476 附近，无移植。无 RT 修改。

测试用独立 IO/StoreValues 和 PreferencesStore(values:)，只替换健康路径、测量、时钟、目标、UI、保存上下文；不筛旧通知。模拟激活读取并应用真实档案，不调用 HAL 或插件。保存调用真实 currentSettingsProfile/saveDeviceProfile，独立 RawGain 解码每次原始 JSON 的 A/B，目标按 10^(dB/20) 独算，容差 0.000002。时钟见登记后推进，错误路径取消、释放 continuation 并 join，成功也 close/join。发现只需静态参数，不实例化完整应用、渲染器或 AUStateStore。

## 实测 E3

run-2.log 中 TRACE 可按场景和 #1/#2 定位。表中行号为第一份，表值为最终原档 A/B，UI 为整条刷新次数，模拟激活不模拟 UI。

|场景|行|期望与实际 dB|A/B|UI|每两份|
|---|---:|---|---|---:|---|
|normal|188|4→6|6/2|2|均符|
|empty|237|4，无写|4/2|2|均符|
|peakLimited|190|4→5|5/2|2|均符|
|switchB|236|B 应留 2，实 4|4/4|2|均反例|
|sameDBNewDevice|221|B 应留 4，实 6|4/6|2|均反例|
|manual|267|A 应留 2，实 4|4/2|3|均反例|
|sameDBManual|297|A 应留 4，实 6|6/2|3|均反例|
|guardThenMatch|327|A 应留 3，实 5|5/2|3|均反例|
|replace|368|新窗应至 6，实 4 无写|4/2|3|均反例|
|lateGuard|136|A 应留 2，实 1|1/2|2|均反例|
|freshGuard|152|A 2→1|1/2|2|均符|
|lateDeviceGuard|168|B 应留 2，实 1|4/1|1|均反例|
|freshDeviceGuard|184|B 2→1|4/1|1|均符|
|fractionalGuard|120|4 遇 1.7→2.5，目标 1.3335215，二读 0 无写无刷新|2.5/2|1|均符|

- 10/10 过期匹配：3499 ms 仍挂起，3500 ms 成功 finish 后按当前值算并写当前档（W:491–498），同值也发生。正常窗、峰值上限和空测量对照通过。匹配结束刷新本身不是增益写证据。
- 2/2 替换：第二窗已登记才释放取消的第一窗，旧 catch 取消共享测量并提前清 matching，第二窗到期 finish(false)。W:475–493；对应 C RealtimeRenderEngine:532–554 共用标志。未证明菜单能反复启动或自然调度概率。
- 4/4 旧 Guard：W:460–470 只消费当前 pending 数值，旧/新 1.0 输入均提交 1 dB，旧通知各多一次刷新。C RenderEvents:53、RealtimeRenderEngine:433–435、1406–1410 无该通知的档案身份。真实旁路或重配可清 pending（444、740），无效 wet 可取消测量（1395）；不能据此宣称真切设备必现。未测实际回调、路由、渲染、插件、用户配置、听感或性能。无 E1 外部引证。

## 执行与证据

用户确认无其他重载并批 A。W 下 umask 077，隔离目录排他创建并核验。两次均按下列命令前台执行，N 依次为 1、2：

```sh
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
FILTER=GainHostScheduleTests
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

run-1 退出 1，接点编译失败 1 次，Controller:464 残留重复旧 preferences 条件，未执行测试；仅删除重复行保留原判据。run-2 退出 1，编译成功，仅 Gain host schedule 两测试。首错日志 122，lateGuard #1 测试行 179 回执不符。rejectsBadReceipts 通过（含漏写、重复、错误目标/设备/原档、UI 等负控）；控制失败、过滤落空、未触达、夹具异常均 0。无后续重跑。

W `git --no-optional-locks diff --check HEAD` 通过，`status -sb -uall` 仅下列两处已跟踪修改，无新增；保留隔离 .build 和全部运行日志。SHA-256：

```
bdb4e8142f5bea454086d33a9df9896f83920de19193d30659436e3d8017a24e  Sources/AudioStage/App/AppController.swift
2262d8d91322c13209b5e5b5d4a58072d3fd7919744717f03d216c4027c29b94  Tests/AudioStageTests/GainHostScheduleTests.swift
94bec88c7b9180df8adc125f5fdf1296714dff6c9930597106be96d9fb1a088e  .build/g0e/evidence/run-1.log
8ed24f6b9c21e20f740718649a9f6ee5977d2a1f01d839a0648b303db317677a  .build/g0e/evidence/run-2.log
```

D 仅本人 r1/STATUS.md、REPORT.md。未暂存、提交、安装或合入。回退由 LEAD 保留证据后不采纳 W 两项差异，以 C 为基线。

FROZEN AS-039-DEV-021 r1 dc884384c22a3229ed7aea252eb7f07aa6d8816b
