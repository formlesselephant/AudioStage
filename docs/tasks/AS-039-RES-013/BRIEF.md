# AS-039-RES-013 r1 · P02 耳机拔出与虚拟输出

Ready，须用户单项委托。按[G0 合同](../RC3_G0.md)仅 LOAD-0，生产只读、限本人两份交接。只读 C 下 `Sources/AudioStage/App/AppController.swift`、`Audio/{AudioSystemMonitor,VirtualReceiverManager,RouteRecoveryStore,AudioPipelineCoordinator,RouteTransactions,ProcessTapManager}.swift`、`Persistence/PreferencesStore.swift` 相关路径，后看 `Tests/AudioStageTests/{RouteRecoveryTests,RouteTransactionTests,RouteVolumeIntegrationTests}.swift`。

用户观察：睡眠或熄屏期间拔耳机，开屏时输出为 BlackHole；再插正常，再拔又回 BlackHole。未知是何设备、模式、谁写、何时切换、第二次屏幕状态或是否出声。不得要求用户复现或自行查看设备、日志、配置。不同于已确认复现。

- 分开清醒、仅熄屏无系统睡眠回调、完整系统睡眠。以 P 实体、V 虚拟、T 第三方为代号，用源码标注事件表追至第二次拔出，含缺通知、先后颠倒、ID 复用和设备延迟枚举。区分有效 Atmos 接管、应用迟到写、系统改选、用户手选以及设备未上报插孔。检查唤醒重建、监听、冷却与失败清理。逐条标明读、请求写、回读、凭据与所有权，避免把观察到 V 当成应用写入。
- 只恢复确属本应用且仍可安全恢复的原物理目标；无法确认不得猜扬声器、抬音量或解静音。指出现有分支能否区分，列最小假 HAL 复现方案、否证条件及仍需另批的无声观测。R-02、账本迟到与本问题不预设同因。不设计永久监控或强制路由。
