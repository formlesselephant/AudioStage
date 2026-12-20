# AS-039-DEV-024 r1 · P06

D HEAD `56fcd575e103cd5c53a2516b9541ee4bb47ae4af`，F 至 HEAD、索引、工作区规定范围无差异。专属 W `AS-039-DEV-024-r1`，C `d228d9c5ce2420be557660e07c5517faa9ba9e6b`。基线干净，树、模板、夹具与原文件摘要吻合。用户确认负载并批 D。

## E3 本轮结果

退出 1，仅命中新增 Swift Testing 两方法，1 绿 1 红。无编译、过滤、未到达、夹具或控制失败。日志行 92–453 NaturalTail，454–601 ExpiredHistory。长窗 8/8 场景、16/16 耳次重播，两份独立初态结果相同。首错日志 461–462，测试第 306 行，48 kHz 4.0 首轮左耳返回后第 152 帧超出 <1e-6 限制。下表从零编号，峰值为返回后 1024 帧绝对最大值，不假定在首差处。

|kHz / 模式|衰减帧估计|旧标 / 返回帧|首差 L/R|峰值 L/R|
|---|---:|---|---|---|
|48 / 4.0|6233|6655 / 27136|152 / 200|0.042608734 / 0.05380628|
|48 / 6.0|6132|6143 / 26624|56 / 85|0.030678293 / 0.038740516|
|96 / 4.0|12465|12799 / 33280|306 / 402|0.04329246 / 0.054627508|
|96 / 6.0|12264|12287 / 32768|114 / 171|0.031170558 / 0.039331816|

每组在 Nearfield 衰减越阈所在 512 帧调用末帧注入 +0.5 反相标，核双耳直接激励；之后 40×512 帧静音均达标。无标、返回前 reset、独立新标 −0.25 控制共 24/24 通过，含各有效延迟抽头。过期组返回无新输入，故非新标、正常在途尾或静音底噪。

短窗 2 速率 × 每速率 4.0 两抽头及 6.0 四抽头 × 3 返回位置 × 2 初态 = 72/72 通过。预热 32×512，Nearfield 第 0 帧旧标 +0.5，实际下一调用在 d−1、d、d+1 返回原模式，新标 −0.25 在返回后 9 帧；均非整分区。d+1 时主抽头已在前一调用输出，不宣称 reset 可逆。无标 72 次、仍可截断的 48 次 reset 均通过；新标与混合双耳共 288 条全长参考比较无非有限值或 >2e−6 首差。例 48 kHz 4.0 d=153 同帧返回左耳旧标贡献 0.1401357，预期 0.14013572，新标抽头 −0.07528355。整链清空会丢失可观测尾，不能以消除长窗重播为由接受。

## E2 解释及边界

C 的 Audio/BRIRLibrary.swift:159–181 通道顺序，PartitionSchedule.swift:6、MIMOConvolverEngine.swift:317–350、378–512、919–928：分区 256/512，夹具调度延迟 0、单抽头 IR。反相消 Mid，用 200 Hz 一阶高通解析脉冲叠加，保留 Float 预热平台，以 12 ms 指数衰减/恢复及恒功率前声道推导，不用分帧互比作真值。4.0 后方 153/201 或 307/403，6.0 另加侧方 57/86 或 115/172。调用入口决定是否推进延迟；越阈调用仍写入，后续纯前置仅推进分频不推进延迟，返回首差与最早有效 d−1 一致。衰减帧由模型估算，不是内部状态采样。无生产接点变更，未跑旧套件、实际设备、真实素材、非零调度、宽包围或其他速率，不推断听感。无执行偏差。

## 复现与交接

W 中 umask 077 排他建立合同隔离目录后实际命令：

```sh
FILTER=shortDelayReturnG0E
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

只运行一次，禁止覆盖。`git --no-optional-locks diff --check HEAD` 无输出，status -sb -uall 仅指定测试 +167/−0，旧断言未动。SHA-256：

- `Tests/AudioStageTests/SpatialTransitionBoundaryTests.swift` `41c739a8b15c2f93effc9f4640bdef6ab587a0dabead2699b6ca6a5e38541b68`
- `.build/g0e/evidence/run-1.log` `7645fd3ff872f1ebdcef7317e7c95ad0433cdf6652f1949dfe318c199508215d`

D 仅本人 STATUS 与 REPORT。W 和隔离构建证据保留，无提交；回退由负责人不采纳该测试增量，C 不变。

FROZEN AS-039-DEV-024 r1 d228d9c5ce2420be557660e07c5517faa9ba9e6b
