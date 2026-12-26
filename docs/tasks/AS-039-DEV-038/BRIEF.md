# AS-039-DEV-038 r1 · G1-G · AU 存储宿主保护

AS-LEAD-01 指名执行。遵守 RC3_G1.md 全部共同约定，唯本轮 W 基线 C 改为 `56706a176a91a5c4a7597b2b9003424bc9cf5a24`，含已验存储层与 IsolatedFixture；W inode 51402011，分支 rc3/g1-dev-038-r1。仅写 W Sources/AudioStage/AU/AUPluginManager.swift、Tests/AudioStageTests/AUStateOwnershipTests.swift，FILTER=AUStateOwnershipTests。D 仅本人 r1 两份交接。G1-G 为独立前台 Release -j 1、本人 W/.build/g1 及其八子目录，按委托开窗。禁止实例化真实 AU、观察器、用户偏好或应用。用可控内存替身测试生产读写决策，不为测试仿造第二套宿主。

用户已定：旧全局 EQ 无归属保留原件、不自动应用、不允许未校准 Wet，允许明确 None；已有设备副本正常使用。仅 P03，不改 P04 插件选择策略。将新 StoreRead 和 Bool 接到实际 AU 恢复/保存，未知或空 UID 绝不走全局。损坏、失败、未决明确报错，阻断工厂回写，能重读恢复；只有确实缺失才可用干净初态，不能把上一台的状态带过去。延迟保存不能串设备或实例；保存失败可见、可重试，不宣称成功。不改变盘上格式。保持当前编译，向主会话交接最小调用约定和必要英文错误；控制器由主会话串行接入。不得编辑其他文件、调音、安装、运行真实服务；冲突停报。