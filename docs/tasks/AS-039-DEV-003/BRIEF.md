# AS-039-DEV-003 r1 · P03 原件保护回归与注入接缝

Ready，另需用户委托。[G0 合同](../RC3_G0.md)为必读。W 为 D 同级 `AudioStage-g0-003`，分支 `rc3/g0-003`。**只授权 LOAD-1 测试源码草案和接缝评审材料，不编译、不运行、不改 Sources。** 唯一新文件 `Tests/AudioStageTests/ProfilePreservationTests.swift`，未来 SUITE=`ProfilePreservationTests`。只读 C 的 `Sources/AudioStage/AU/{AUStateStore,AUPluginManager}.swift`、`Persistence/PreferencesStore.swift`、`App/AppController.swift`、`Package.swift`、`Tests/AudioStageTests/{AudioStageTests,SafetyTests}.swift`。

- 两个存储当前都要求具体 UserDefaults。先设计一个最小、仅覆盖实际使用方法的内存键值注入接缝，给出精确 Swift 声明与最小生产差异建议，保留现有初始化调用、默认值、并发隔离与序列化。只写在 REPORT，不落生产。测试文件可以引用明确标为尚待批准的内部接口，不伪称已经编译。禁 UserDefaults.standard、suite、继承后调用真实初始化、真实路径、私有 API 或复制一套存储实现。
- 测试草案应可在接缝合入后直接走原 loadState/saveState、deviceProfile/saveDeviceProfile。假内存旧 blob，显式测试临时状态目录；未来用合成根内普通文件占位阻挡创建目标目录，不改系统权限。覆盖两写失败、全局成功设备失败及解除后的不同先后、正常和缺失。检查唯一可恢复副本与归属，不仅看第一次返回。另用合法 JSON 单项损坏、全坏和正常双档，尝试写 A，独立检查原字节和 B；不能以整表解码 nil 代替覆盖证据。
- 提交物是测试草案及接缝建议，标明未编译、未执行、无动态分母。说明 plist 暂读错和完整 apply/save 链仍需什么注入，保持 G0 未完成。冻结后由负责人核行为等价性，再另派执行轮次，不占 D 槽、不自行恢复。
