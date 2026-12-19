# Beta 3.2 · 实际增益链核对与停止条件

[上一轮无插件参考](../beta31/README.md) · [进度](../../README.md)。本轮获准只读核对设置，并以独立实例可靠恢复为继续测音乐的前提。仅完成配置核对和实例预检，没有进行音乐渲染。

- 按 HAL 默认物理设备 UID 核对设备档案、插件选择和该设备对应的状态文件。直接只读解析，不调用可能迁移全局状态的 `AUStateStore.loadState`。当前保存的 Stereo 空间布局关闭，Output Gain 为 0 dB；选中了插件，保存的房间不代表正在经过 BRIR。插件总输出已有负增益，不能把前次无 EQ 的 Nearfield 实验当作当前使用场景。磁盘快照不能证明当前运行实例的实时参数。未入库用户 UID、插件状态、参数表或路径。
- ZL Equalizer 2 AU 1.4.2，组件和保存状态的类型、子类型及厂商匹配。对独立测试进程施加禁网络和禁写盘的沙盒，目标是新建进程内 AU、回读比对已保存的参数并用合成信号核对响应。预检返回 `NSOSStatusErrorDomain -128`，未通过身份、参数和响应的完整验证。该错误名为 `userCanceledErr`，没有证据表明用户手动取消。未宣告插件损坏或不能正常使用。
- `AudioComponentGetDescription` 的 flags 为 0，无 `SandboxSafe` 标记；组件声明 `network.client` 和 `temporary-exception.files.all.read-write`。本机 SDK `AudioToolbox/AudioComponent.h` 的 Sandbox-Safety 说明：系统会对比资源声明和宿主沙盒限制。权限冲突是合理解释，不证明插件实际发起过网络或写盘请求。没有挂起或放宽沙盒、申请额外权限、重签组件、接触运行实例或用其他配置替代。
- 预检前后保存状态摘要前缀一致，检查后再次读取完整摘要一致。Beta 2.3 仍运行，未放音、未切设备、未修改配置或应用。避免把插件全局输出标量当作各频带实际增益；也不依据此次未完成的实验改变余量。后续可单独授权仅按已读参数做静态近似，必须与真实 AU 验证分开标记。
