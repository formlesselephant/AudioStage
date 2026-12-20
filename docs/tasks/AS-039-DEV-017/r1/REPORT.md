# AS-039-DEV-017 r1 · P01 可信镜像换代

D HEAD `56b5d7174ddad049e2f6c029f19ff8ced97cc611`，限定工程路径相对 `e20380ba0af4639cad146b61fefceabc808af235` 至 HEAD、索引、工作区无差异。W `AudioStage-g0d-dev-017`，`rc3/g0d-dev-017`，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`，Sources、Tests、模板对象与合同一致。首次干净，无缓存。仅本人复现，未修复。

## E3 · 本轮实测

预注册见同目录 STATUS。10 个新 manager，各自内存依赖。真实 activate、matchesRoute、首次 finish 成功，P=11/P，V=22/V，全程身份不换；首次把 V 的 .90/1 写成 P 的 .60/0，两次成功写 V，绝不以旧 V 授权。保持 awaitingPhysicalCheck。只在可信 seed 后改 V，不把外部操作计作程序写。第二次 finish 均成功。以下统计自首次 seed 后至换代后旧、新通知送达，写入均 accepted=true：

|场景|第二次 finish 前 P / V|送达后 P / V|每例程序写|符合预期|
|---|---|---|---|---|
|不变|.60/0 · .60/0|.60/0 · .60/0|0|2/2|
|降幅早到|.05/0 · .05/0|.05/0 · .05/0|P 音量 .05 一次|2/2|
|降幅晚到|.60/0 · .05/0|.60/0 · .60/0|V 音量 .60 一次|0/2|
|静音早到|.60/1 · .60/1|.60/1 · .60/1|P 静音 1 一次|2/2|
|静音晚到|.60/0 · .60/1|.60/0 · .60/0|V 静音 0 一次|0/2|

首错 `Tests/AudioStageTests/MirrorGenerationTests.swift:146` trial=1 volume late。1 suite / 1 test，4 issues，均为晚到，4/4 覆盖已发生的操作。联合断言在实值不符时短路，写方向与次数按日志逐条复核。并非旧代越权写 P：换代后旧回调无属性读写，新代有读；再把 V 改为独特 .03，旧代零读写、新代同值向 P 成功写一次，10/10。解除恢复 P、监听清空、再送零读且无新增写 10/10。无夹具或控制失败。

## E2 · 边界

`Sources/AudioStage/Audio/VirtualReceiverManager.swift` 仅接入 UID、默认 ID、属性 IO、恢复和监听替身。默认 init 保留系统依赖、弱引用及异步块；显式假端不建 registry 或恢复目录。激活失败仍走恢复，显式解除并 defer 兜底，析构无系统注册。假监听只保留并送达主 actor 闭包，不筛代。真实 remove 递增代号，finish 从 P 重播种，`OutputControls.swift` 的 seed 清缓存并写 V，使尚未传播的下降或静音消失；旧通知被挡，新通知已读回重播种值。没有证明真实 HAL 顺序、触发概率、声学输出、发现、账本或授权。未执行 prepare、系统回调块或 AppController。018 最小只读交界：固定 C 的 `Sources/AudioStage/App/AppController.swift` 首信号路径中 matchesRoute → verifyVolume → finishPhysicalCheck → verifyVolume → matchesRoute，authorize 成功后才 enableVerifiedMirror；不推断其余 gate，018 无需等待或调用本 W。

## 复现与冻结

W 内 umask 077，排他创建合同规定的私有构建目录，核实所有权、0700 和真实路径。无外包；仅 Swift Testing 点名发现运行，不执行已有测试或应用。实际命令为 `docs/tasks/RC3_G0D_RULES.md` 唯一构建命令原样执行，`SUITE=MirrorGenerationTests`，W 为当前物理目录，B 为 `.build/g0d`，SDK 由 xcrun 解析，清空环境，release -j 1，run-1.log。退出 1，编译链接完成，CLT 链接搜索目录警告未阻断；无重试。LOAD-2 A 前台结束，无在途任务。`git --no-optional-locks diff --check HEAD` 退出 0，复核实际差异及 `status -sb -uall`，仅以下 M、??；日志在隔离缓存。SHA-256：

- M `Sources/AudioStage/Audio/VirtualReceiverManager.swift` `d22e24e3aa3826db222549bb98759144959241d967ffec5beef4c8ca9f43baa7`
- ?? `Tests/AudioStageTests/MirrorGenerationTests.swift` `329a8c29eca39147cde7754a415b6790c74d7d6d2dabc472638fa0fe2c8870de`
- `.build/g0d/evidence/run-1.log` `3d8a88a927e34dcf192c0cdfaca88c561bcdb2fca24207fa4433509edd4ff5fc`

回退：不集成本 W 两文件即可保留 C；保留现场、无暂存提交、清理、安装或真实设备操作。交 AS-LEAD-01 审核。

FROZEN AS-039-DEV-017 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46
