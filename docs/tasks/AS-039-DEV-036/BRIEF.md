# AS-039-DEV-036 r1 · P01 待机保护 · G1-F

D 的 `docs/tasks/RC3_G1.md` 首批共同约定、运行与冻结方式全部适用。W inode 51390847。先 LOAD-1，G1-F 需主会话另行开放才可构建。独写 W `Sources/AudioStage/App/AppController.swift` 待机与静音放行关联局部、`Sources/AudioStage/Audio/AudioPipelineCoordinator.swift` 待机转场与必要离线测试初始化、`Tests/AudioStageTests/StandbyProtectionTests.swift`，FILTER=`StandbyProtectionTests`。只读 Git 参考 `f4a7bd5e2de14dd5ad925b70579a5e5bef1b0241` 的这两个源码及 `Tests/AudioStageTests/StandbyTapLeaseTests.swift`。你是当前唯一控制器写者，不写路由、AU、增益或其他文件。不能为测试大改控制器。

修复自动待机在首次信号核验前、拒绝或关闭警告时撤销唯一保护 Tap；在不可逆停图前复核有效授权、代次、活动/取消及路由 revision。不能只在 finish 阻止后续操作。正常授权后仍可待机，明确用户停用、睡眠/断开与退出语义不扩大。保留 gate 排空、失败与真实路由安全约束。用最小可判错对照验证实际行为和正常恢复，不引入正式业务测试框架。只用离线假 HAL 和明确不启动 reset relay 的初始化；禁实例化 AppController、真实设备、普通事件线程、defaults 或用户偏好。若确有不可兼容安全冲突，停报。G1 后续控制器接入由主会话在你停写后另做。
