# AS-039-DEV-018 r1 · P01 待机和保护票

D development/v3.9.0 `56b5d7174ddad049e2f6c029f19ff8ced97cc611`，限定路径自 e20380ba0af4639cad146b61fefceabc808af235 至 HEAD、索引、工作区无差异。W AudioStage-g0d-dev-018，rc3/g0d-dev-018，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`，共库；首次状态干净，无构建目录。Sources、Tests、模板对象与合同一致。

## 结论与复现边界

E3：物理会话仍归原设备、尚需首信号检查时，30 秒无活动到期能拆掉原目标 Tap。并非错误接受旧票，也未测到实际放音。预注册见 STATUS：待授权应留原图；授权后能出假 PCM 且能正常拆图；取消和过期 revision 不应拆图。参考测试在预注册后读取。单 suite、单参数化测试，7 例各两份新初态，14/14 到达，8 个对照通过，6 个保护断言失败。首错 run-1.log:97，beforeSignal 第 1 次，StandbyTapLeaseTests.swift:185 intact。其余五错同一断言，无夹具或清场失败。

| 输入 | 实测 |
|---|---|
| 29 秒恢复并注入取消 | 2/2 已取消，无到期副作用，原图仍运行 |
| 捕获 revision 后同步换图 | 2/2 仅活动查询、清待机计时器，新图运行且当前授权挑战成功 |
| 首块后正确授权 | 2/2 首块静音，授权后 12 块中有非零，正常拆图 |
| 授权后 pause 抛错 | 2/2 关 gate、error、假释放一次、清计时器，无成功完成；解除假故障后前台 stop |
| 未首信号 | 2/2 失去 Tap |
| 首块后未答 | 2/2 失去 Tap；拒绝和关闭同为无授权输入，不另计 UI 样本 |
| 旧物理票 | 2/2 旧票不能完成首检、不能授权，下一块仍静音，到期仍失去 Tap |

六个反例均为 activity → pause → unregister → aggregate → tap → activity → standby → clear。实测终态 paused、revision +1、gate drained、无注册、目标为空，standby 是传给假收尾的请求，不是重连后的应用状态。每例先核显式 96 kHz 设备、选定目标、运行注册、物理所有权；固定 DAC 无可写控件，内存 StoreValues。非空首块为独立非零双声道 512 帧，输出 NaN 预填，核 noErr、全有限、输入不变和静音；首块前当前授权失败。授权正控和过期 revision 例用当前票验证首信号可消费，未答组不消费票、不直接读取私有原子位。

## 给 020 的差异与并发边界

E2：AppController 原 1479 起将计时任务提取为 standbyDeadline，默认等待 30 秒、MainActor 弱 owner、两次活动查询、取消、defer 和错误分支顺序保持。到期只按活动及运行态进入非保留 transition，没有传入保护状态。协调器仅新增显式离线干图初始化，关 gate 不注册 wet relay；默认初始化、串行队列、淡出等待、revision 与停图未改。捕获 revision 在排队前；队内淡出后再核 revision 和取消，停图递增 revision，prepare 后再验，finish 才通知重连。未模拟队内抢占、真实回调并发或淡出 PCM，未用 sleep 猜时序。29 秒为虚拟等待中注入取消，不覆盖外部活动调度、实际 sleep 抛错或 UI。未实例化完整应用、监听、实际 HAL/AU、虚拟管理器、真实偏好或设备；未验证真实警告、重连、听感或硬件风险频率。无业务修复、写权转移或独立认证。

## 命令与保留

W 前台 umask 077，排他创建合同目录，逐项核物理路径、所有者与 0700。Package 无外包，Swift Testing 过滤本人 suite，无其他测试运行。实际按 docs/tasks/RC3_G0D_RULES.md「计算窗口与唯一构建命令」原命令，SUITE=StandbyTapLeaseTests，W 为当前树，B=$W/.build/g0d，SDK 由 xcrun 取；环境、插件与链接参数同合同，日志 .build/g0d/evidence/run-1.log。swift test -c release -j 1，退出 1，构建完成，CLT 链接搜索路径 warning，未重试。git --no-optional-locks diff HEAD、diff --check HEAD（通过）、status -sb -uall 核仅下列两改一新增，日志在构建目录。SHA-256：

- `Sources/AudioStage/App/AppController.swift` a5f0fc9c89fb9c302e9a5b7bc532135baed34d2229d9d7a298689d4b8f471cdc
- `Sources/AudioStage/Audio/AudioPipelineCoordinator.swift` a0cc7df79d45634f2b4c8ed385776d494c9984ec3324600b0036007896b358f8
- `Tests/AudioStageTests/StandbyTapLeaseTests.swift` ff9323611dc8f8f220e15bcf7920d46695b17fbf657a50ae61390e70c3ce39f3
- `.build/g0d/evidence/run-1.log` d6e36e4558243e18b9cd7a048047070120314ec223e64a6ea0c46d3af380d30b

回退：LEAD 可不采纳 W 差异，基线 C 不变。未暂存提交、清理或安装。任务均前台等待完成，无在途任务；释放 B，保留 W 与证据。

FROZEN AS-039-DEV-018 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46
