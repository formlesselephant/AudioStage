# AudioStage 3.2 · 切换到 Atmos 7.1.4 后静音的排查计划

目标：先定位信号第一次消失的位置，再改对应环节；不把「菜单显示 Running」等同于「IOProc 有非零信号」。准备好物理耳机的回切路径；测试音从 PCM `−30 dBFS` 起步，避免切输出时的意外高音量。

## 1. 建立最小复现

1. 记录故障时的物理设备、播放器、macOS/BlackHole 版本、`Auto Sample Rate`、`Auto Standby` 和菜单状态。先保持原设置复现一次，然后关闭自动采样率和自动待机，双方固定 48 kHz，`Plugin → None`，`Stage → Built-in`。
2. 用同一份确定有声的本地 2.0 PCM，在 `All System Audio` 播放正常后切到 `Atmos 7.1.4`。记录切后菜单状态和系统实际默认输出。再停播重开文件，区分「仅切换时原播放器未迁移到新设备」与「新打开的流也静音」。
3. 在 Atmos 源下开、关 `Bypass`。如果 Bypass 也静音，先查设备接管、输入解包、输出和主淡入；**Bypass 不绕过 BlackHole、IOProc 或主输出包络**。若只有湿声静音，再分别比较 Built-in、BRIR 和 AU，先不引入 Apple Music 的 Atmos 自动判断。

## 2. 沿链路找第一个断点

| 位置 | 记录什么 | 如何解读 |
|---|---|---|
| HAL 启动与接管 | `AudioHardwareCreateAggregateDevice`、IOProc 注册、`AudioDeviceStart`、布局写入、采样率写入、默认输出写入的 OSStatus；回读默认输出、两设备与聚合设备的实际采样率、首选布局和音量/静音。 | 未切到 BlackHole 或状态有误，先查接管。现有 `AppController.reconnectPipeline` 先启动聚合设备，再调用 `VirtualReceiverManager.engage` 写布局及切换输出；重点看切换前后格式是否变了，不能直接假定顺序就是根因。 |
| BlackHole 环回 | 用隔离的诊断程序把已知低电平信号定向播放给 BlackHole，不改系统默认输出；先直接读 BlackHole 输入，再读诊断用聚合输入。 | 直读就为零：查播放器实际输出、设备音量/静音、驱动。直读有而聚合读不到：查子设备流、时钟/采样率、启动或重锁时序。 |
| `RealtimeRenderEngine.processIO` | 记录回调是否运行；首次和变更时抓输入/输出 `AudioBufferList` 的 buffer 数、各 `mNumberChannels`、`mDataByteSize`、`nil` 状态；保留逐通道峰值与识别分支。 | HAL 输入非零、解包后全零时，重点查 `readDiscrete12Input` 的 `≥8ch` 交错和 `≥12` 单声道假设。用实际 stream map 识别 BlackHole，不用猜数组偏移。 |
| 渲染与物理输出 | 对比解包后、Stage 后、AU 后、主淡入后、最终DAC buffer 的峰值；记录 `active/masterMuted/waitingForSignal` 与输入/输出帧数。 | 解包有声但最终无声：确认 DSP、淡入状态与设备输出 buffer 是否匹配。如果回调中的物理输出已有信号但听不见，再看 DAC 端音量、静音、实际连接。 |

调试版在实时回调中只写预分配计数器或快照，在非实时线程读出；不要在回调中打印或动态分配。诊断结束恢复原默认输出、采样率和自动选项，不把系统留在无消费者的 BlackHole 上。

## 3. 修复后的验收

- 48、96 kHz 各验证一次：2.0 原位切换及新开流，12 声道 PCM 轮流发声（包括 LFE 和四个高度声道），确认 12 路顺序并检查串扰；再测 5.1 / 7.1 回退。
- 先 Built-in 与 Bypass，再换这次的 Studio BRIR；最后才加 AU、自动采样率、待机，以及 Infuse / Apple Music。每次只加一个变量。
- 来回切源、播放器停开、DAC 拔插、休眠/唤醒和异常启动失败后，确认没有持续静音、没有路由留在 BlackHole，也不影响普通立体声捕获。

本轮只制定计划；未切换系统输出、未改应用代码、未执行真机复现。
