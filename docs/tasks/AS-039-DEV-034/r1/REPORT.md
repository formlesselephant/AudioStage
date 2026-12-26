# AS-039-DEV-034 r1 · T014 · G1-D

渲染侧修复已在独立 W 完成，限定回归 7/7。尚需主控与协调器接入带票消费、意图失效及任务身份；未验收，不能把兼容无参异步调用当作已修复。未改限制器、增益范围、调音、UI 或其他模块。

## 版本与反例

- D `development/v3.9.0` 签发 F=`b9f3d4d0729a35c8824955feea05fc3e737c9e73`，AGENTS、BRIEF、RC3_G1、ENGINEERING_SOP 四项 F/index/原件同一。W=`../../active/g1/AS-039-DEV-034-r1`，inode 51371148，`rc3/g1-dev-034-r1`，HEAD=C=`df3b0f1c2895e60c702f42e94b25379a6882acf2`。工程基准按合同 0a0d070；实测对象 C 与其三文件差异。先登记预期，再查指定历史 `6b61f74b` 同名用例和渲染器差异；未保留分字段探针。
- 旧实现先读活动布尔，末尾无代际地取消或消费 reset，再独立存三字段。控制面即使先 exchange 关闭，也挡不住已在途写。若先读第一块 Dry，RT 此时提交第二块，再读 Wet 与峰值，三者不属同一快照。96 kHz/512 双声道，充分预热、单位增益，Dry 为 0.0625、0.23，假块 Wet 为 0.125、0.375。限幅器低于阈值，191 帧延迟：两块每声道 Wet 功率 P=(703×0.125²+321×0.375²)/1024。完整值 10log10(P/平均 Dry 功率)=+2.8549 dB，峰值 20log10(0.375)；混用第一块 Dry 则 +11.471 dB。此混组是时序/数学对照，非声称 C 自然调度撞中。
- `run-1.log`：C + 最初五测，编译成功，退出 1，3/5 用例失败、6 个问题。同步假块在真实离线 processIO 入场后制造窗口切换：旧块误交 0/-18.0618，旧统计使新窗增益、峰值偏差 14.1327、9.5424 dB，旧失败块取消新窗；Guard 关开后仍消费 3.5218253 dB 且新块被冷却。正常两块和无效 Wet/静音对照通过。
- `run-2.log`：退出 1，新增协议测试在 Swift Testing 宏里直接用不可拷贝接收者导致编译失败，改为先取局部结果再断言；不计红测。`run-3.log`：退出 0，1 suite，7/7，含生产协议写中关窗、旧提交跨新窗、同值不同票、一次性消费及自动修剪后 112 块仍冷却、第 113 块恢复。CLT 搜索路径 ld 警告，未阻止链接。

## 实现及并发边界

- `RealtimeRenderEngine.swift:876,1412,1423,1561`：RenderGate 排他准入后、读图和增益前捕获 Match/Guard 票。单一 RT 写者；控制面 begin/finish/cancel/失效/消费必须串行。新 `MatchPublication.swift` 以 UInt64 高 62 位窗号、低两位 closed/empty/writing/complete。旧无效块只按原票 CAS 关闭；有效块先一次条件占用，首块重置 RT 累计量，三字段写完才 release CAS 完整。控制面同一次 acquire-release RMW 关窗并检查旧态：完整才读，写中返回 nil；关窗后同窗无法再次占用。旧块即便占用后遇新 begin，也不能完成旧提交；下一生产者由 Gate 串行，按新窗首块重置。无新增逐样本工作。
- Guard 同一 UInt64 绑定代际和 Float 载荷，按入场字 CAS 合并同代最大值，成功才冷却和唤醒；失效或按完整票消费均换代，旧票不能清除新请求。事件位只是合并唤醒，主线程取当时有效的票后才交给宿主。合法投递的 600 ms 冷却不因写增益而重置。实际使用假设同一迟到操作不跨 2³² 次 Guard 换代或 2⁶² 次 Match 开窗；票仅限同一渲染实例。
- RT 成本：入场两次 acquire load 代替原 Match 布尔读取；有效测量两次单次 CAS、三次 relaxed store 取代 reset exchange 和三次存储，无效测量至多一次 CAS。Guard 仅达阈值且未冷却时一次 CAS。无新增重试、锁、等待、回调、日志、分配、析构或跨 Actor；源码约束，不是性能或 IR 证明。

## 调用方必须接入

1. `AudioPipelineCoordinator` 同签名转发 `invalidateGainIntent()`、`@MainActor func setOnAutoClipGuardRequested(_ handler: @escaping @MainActor @Sendable (UInt64) -> Void)`、`func consumePendingAutoClipTrimDB(for ticket: UInt64) -> Float`。现有 Match 三方法保留。不要同时注册两种 Guard 监听。
2. `AppController` 原 129/418 附近改用带票 handler，优先直接在 MainActor 同步处理；如延后，保留原票并核实例/意图，消费必须传原票，0 则不操作，不得回退无参或重取新票。检查运行、非旁路、无故障、Guard 开、目标仍有效，同步消费并应用，不在中间 await。旧无参 API 只兼容同步读取当前值，不能辨认延后任务。
3. 控制面更换设备、配置档、图或处理意图时同步失效，撤销旧 Match 任务并更新身份；跨异步切换须在新上下文启用前再隔断过渡期事件。渲染器在停用、进入旁路、重配采样率/AU 块、写输出增益时已失效两者；Guard 开关、Match 开始另使旧 Guard 失效。Match 旧任务醒来及 catch 均先核身份再 finish/cancel 或改 UI，不能无条件关闭新任务。旧增益自动修剪也不能沿用先前 Match。

## 执行和范围

G1-D 由主会话明确开放。W 包无第三方依赖；唯一过滤名，发现参数为常量，偏好调用位于其他测试体。夹具仅进程内合成缓冲、同步假块，预热检查 PCM、调用次数/状态/故障、关 Gate 核 drained 后释放。未注册监听或 IOProc、未接真实 AU/HAL/设备/服务或偏好。未跑宿主异步链、全量回归、TSan/ASan、优化 IR、压力或性能；由主会话另审接入和集成。单前台逐次命令如下，N=1、2、3，合同私有目录已排他创建；每次记录退出码见上。

```sh
umask 077
B="$(pwd -P)/.build/g1"; SDK=$(xcrun --sdk macosx --show-sdk-path) || exit
FILTER=MatchPublicationTests; N=3; set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

`GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 通过；新增文件另查无行尾空白。`git status --short -uall` 只有以下一改两增，原件和日志留 W。回退：不纳入该差异即可保持 C；若已集成，由主会话协调还原 C 渲染器并撤下两新增文件及依赖新 API 的调用改动。本轮未操作索引、分支或提交。

```text
b6f97bdfb0f77ce8b5900c6ccedb262ce8d961116f4e08819990f3fe54a4a5b3  Sources/AudioStage/Audio/RealtimeRenderEngine.swift
7fba0471f9c9e87bb256a3f587b3da6427c7abfbae8802275d75f86ec7b114c8  Sources/AudioStage/Audio/MatchPublication.swift
c2fdecaea60c2d6e3c37466d8ab44246b73ee7c6eec42300e4dfeef5f0d991dc  Tests/AudioStageTests/MatchPublicationTests.swift
e6994c892edb94eff306bf3f9ce2929ae330511a8f04e18adc1248a085e9bb6a  .build/g1/evidence/run-1.log
bcf2705c22ecf9006773fac4b878ff9c0dc2746fe5db2980d54f9a47f245cde3  .build/g1/evidence/run-2.log
60712f145b03661cda003608c4be0e0c90237f89389cde5044f08f6ced145202  .build/g1/evidence/run-3.log
```

FROZEN AS-039-DEV-034 r1 df3b0f1c2895e60c702f42e94b25379a6882acf2
