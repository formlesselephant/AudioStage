# AS-039-DEV-027 r1 · P07 双链回执 · LOAD-2 A

D HEAD `b2683bf03c01a64ab3cd2acb792545e7b87d0ce4`；限定六项对 F `56fcd575e103cd5c53a2516b9541ee4bb47ae4af` 无差异。专属 W `rc3/g0e-dev-027-r1`，C `717149b7f4c4d73fcec53e1f54248f88bdb13787`。Sources `2e0a42f0eb281ba95921d8713c0eedb630608661`，Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`。

## 实际状态

原会话确认 LEAD 已分配释放的 A 窗，无冲突，用户批准一次前台。W 原始 clean，唯一新增未跟踪 `Tests/AudioStageTests/RoomSlotHandoffTests.swift`，SHA-256 `5c48a78e98fa098d68ff01e7b218449e55dff21ef6b8663d262e6e152ba98283`。D 仅本人 `r1/STATUS.md`、`r1/REPORT.md`。W `git --no-optional-locks diff --check HEAD` 无输出；另查新增文件无行尾空格，`status -sb -uall` 仅此文件。另有隔离构建 `.build/g0e/`，十个新目录逐一核实物理路径、本人所有、0700。唯一运行日志 `.build/g0e/evidence/run-1.log` SHA-256 `1ca28e3132da76dbb6a0b049a84d16c8703a1dbe293aec254d2a2cc89f17d6fb`。退出码 0，无首错；ld 提示 CLT 的 Developer 下库与框架搜索路径不存在，未阻断链接。无重跑、无命令偏差。保留 W，回退由 LEAD 排除唯一新增文件即可。

## E2 · 固定 C 的实际接点

- `Audio/RenderLifetime.swift:13–46,62–98`：关门只拒绝新 reader；奇数票未变不回收。begin 留 candidate，publish 更新 active、清 incoming，按截止票保留旧 owner。`Audio/RealtimeRenderEngine.swift:634–684,1685–1777,1887–1957`：两个私有原槽由渲染器操作；commit 也写 done，不能反推淡化完成。`Audio/RenderEvents.swift:28–43` 的 relay 由 listen 启动，本夹具不注册。仅内存建 IR，URL 只作元数据，不实例化库或应用；复用 `BypassHistoryTests.Rig:9–34` 的内存 IO、无 AU、HAL、监听、偏好、任务或新生产接点。初始化及清理均在关闭的图；抛错先归还已取租约，drained 后取消候选、清两槽。测试发现仅常量参数，无全局图。
- `Audio/AudioPipelineCoordinator.swift:122–134,270–284,380–451`：匹配基于已持有引擎；串行作业可取消，但发布后同 revision 仍走提交，退役等待超限不等于可释放。活跃链与空闲链不能都按有 DSP 淡化处理。

## 实际命令 · W 内 umask 077

```sh
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
FILTER=RoomSlotHandoffTests
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

## E3 · 本轮合成实测与对照

FILTER `RoomSlotHandoffTests`；仅命中 Room slot handoff，publicationAndRetirement、idleCommitPreservesOtherHistory 各 2 个副本，4/4 参数用例通过。按测试循环及无提前退出推得交接 8/8 图、空闲替换 4/4 图；非框架独立计数。16 次租约交接中 12 次 DSP 淡化、4 次无回调提交。编译、过滤、控制、未到达、夹具失败及产品反例各 0。48 kHz、512 帧、16 通道内存输入，FL 脉冲，hint 选路。A/B 符号相反，音乐/Atmos 幅值不同。先验路由、稳态幅值和零调度延时。以 2160 帧边界前后 done、混合中点及提交前后指纹区分阶段；另一组 begin 后不送 IO 即提交，非 DSP 完成。真实 gate 租约跨提交，收集失败与旧弱引用存活成对检查，关门不代替 leave；退出再收集，旧引用须消失。回 A 用全新实例；切路再查同伴。空闲链直接提交无票，活跃链跨块第二抽头必须保留，继而静音，再切路看新指纹。无等待猜测或 PCM 日志。

## 未覆盖与最小后续验证

`App/AppController.swift:631–679,686–746,785–829,848–880`：选择先改偏好，单项会取消批次及同链任务；若 A 仍匹配已提交引擎，可能在 B 已发布未提交时提前返回。若 B 随后提交，最后意图是否仍为 A 需宿主验证，非本轮已复现缺陷。后续需可隔离的选择入口、加载与提交屏障，分别在 B 发布前、发布后提交前、提交后发回 A；记录请求代次、取消、匹配短路、批次两链实际提交或停图、最终引擎与偏好及输出。若 B 被安全撤销且最终 A 一致，或 B 后确有 A 再提交，则反证丢意图。手动 A→B→A 不替代这些回执。未测真实并发 DSP、宿主超时、设备、听感及其他帧率。

FROZEN AS-039-DEV-027 r1 717149b7f4c4d73fcec53e1f54248f88bdb13787
