# AS-039-DEV-003 r1 · P03 · LOAD-1

仅静态 E2 与待审草案。未编译、未执行，无动态分母、退出码、日志或实测断言值；不是红测或 G0 通过。已知假设来自委托、合同与 BRIEF；先记预期后查点名测试，未用历史结论。

D `development/v3.9.0` HEAD `fa9fa8af718b00706e61bdc0cebe0b7075e5dd56`。W `AudioStage-g0-003` 分支 `rc3/g0-003` HEAD 精确为下方 C，共库，首次干净。C 三对象依合同顺序为 `2e0a42f0eb281ba95921d8713c0eedb630608661`、`6a609eb522cbcc5b08670c0fade3307b1652c888`、`d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07`，与 RC 2 一致。D 限定路径 C→HEAD 及索引、工作区无差异。W `git --no-optional-locks diff --name-status HEAD` 空，`git --no-optional-locks status -sb -uall` 仅新增未跟踪 `Tests/AudioStageTests/ProfilePreservationTests.swift`，已逐行复读，`shasum -a 256` 为 `25ef532faba564f9e446a05bb8f1fcd4d6bec68847e5c741d6313bedbbcefe0e`。未改生产、既有测试、包或索引。

## 仅供评审的接缝，不含修复

在 `Sources/AudioStage/Persistence/PreferencesStore.swift` 文件作用域增加内部协议；两类均保留 `@MainActor`。保留 Bool、Float 专用 setter，避免原来标量重载改走 Any。Foundation 直接作见证，不复制、不包装持久化逻辑。

```swift
@MainActor
protocol StoreValues: AnyObject {
    func object(forKey key: String) -> Any?
    func data(forKey key: String) -> Data?
    func string(forKey key: String) -> String?
    func stringArray(forKey key: String) -> [String]?
    func bool(forKey key: String) -> Bool
    func float(forKey key: String) -> Float
    func set(_ value: Any?, forKey key: String)
    func set(_ value: Bool, forKey key: String)
    func set(_ value: Float, forKey key: String)
    func removeObject(forKey key: String)
}
extension UserDefaults: StoreValues {}
```

替换 PreferencesStore:173、199–203：

```swift
private let defaults: any StoreValues

convenience init(defaults: UserDefaults = .standard, initializationCeiling: Float = 0.66) {
    self.init(values: defaults, initializationCeiling: initializationCeiling)
}

init(values: any StoreValues, initializationCeiling: Float = 0.66) {
    precondition((0...0.66).contains(initializationCeiling))
    self.initializationCeiling = initializationCeiling
    self.defaults = values
}
```

`Sources/AudioStage/AU/AUStateStore.swift`:7、13–14 同理；以下末尾注释位置保留原 15–23 行整个分支，非新增默认路径：

```swift
private let defaults: any StoreValues

convenience init(defaults: UserDefaults = .standard, stateDirectoryURL: URL? = nil) {
    self.init(values: defaults, stateDirectoryURL: stateDirectoryURL)
}

init(values: any StoreValues, stateDirectoryURL: URL?) {
    self.defaults = values
    // Keep the existing if let stateDirectoryURL ... else ... block here.
}
```

两个 final 类原参数标签、缺省值及引用身份不变；测试只传 `values:`，AU 必传合成 URL。生产 key、调用次序、二进制 plist、JSON、错误吞并和删除时机均不变。内存替身只支持所写类型，不声称模拟系统转换、域或持久性。负责人需核 Swift 6 见证、隔离、重载选择和旧调用兼容；C 尚无接口，不能直接编译草案。

## 可证伪预测与入口

行号相对 C 的 `Sources/AudioStage` 及 W 草案。每个参数组合先正控，后两份独立目标；计划 4+2+2 组合、16 份目标初态，不是实测次数。控制失败、未命中、夹具错误均不作红测。`AudioStageTests.swift`:81–110 的正常往返和 `SafetyTests.swift`:82–87 的具体 defaults 注入不能替代失败后复读。

- `failedMigrationPreservesFirstOwner(globalWritable:otherFirst:)`：46–60 先核缺失、正常迁移、显式更新和重开隔离。65–101 用普通文件占 States 或其 Devices，首读 A 返回 owner=A 且占位字节仍为 42；预期标志 false。`AU/AUStateStore.swift`:73–111、124–134 先尝试全局再设备；两写均失败仍走 53–63 删除唯一 blob，预测 88 原 Data 变 nil、94/100 A 缺失。只挡 Devices 时 85–86 要求全局字节完全相等；解除后 A 先应恢复，反证不是所有失败都丢数据。B 先则未置位可让 B 领取 A，预测 95/101 B 非 nil，A 缺失。跨重建仍由首次获得旧状态的 A 独占是依据 66–72 防串档意图的待审约束，不等同于已有持久归属记录。标志 true 单独不能证明成功，缺失也会置位。
- `failedExplicitSaveRetainsOnlyBlob(device:)`：107–125 直接走 41–64 全局或设备保存，合法 replacement、根阻挡，预测 120 原 Data 变 nil、124 解除后 A 读不到旧值；失败不应提前清理。占位与返回值结合源码推导路径，未插桩统计系统调用。
- `damagedTableSurvivesWriteToA(bothDamaged:)`：141–153 缺失与正常双档写 A 后 B 不变；155–169 合法 JSON 将必需 Float 改为字符串，逐项证明 A 坏、B 正常或亦坏。`Persistence/PreferencesStore.swift`:573–584、613–619 将整表解码失败折为空表；尝试保存 new-A 后预测 172 字节不等、176 B 消失。若 B 尚在，178–179 独比 B 对象和单项解码，顺序无关。假设未获修复许可时应原字节保留，不规定 UI 提示或恢复策略。

## 缺口及交回

`AUStateStore`:114–121 将缺失、暂读错、损坏合为 nil。需另注入可按 URL 和调用序号抛错的 Data 读取及写入记录器，预置有效设备文件、首次暂错、再读恢复并核原件未被覆盖。`AU/AUPluginManager.swift`:226–233、283–290 有恢复/待恢复门禁及工厂回退；`App/AppController.swift`:559–595 已启用且切换 UID 时读 nil 会触发保存。完整链须隔离设备查询和启用状态、插件选择与假 fullState/工厂态、pipeline/窗口、加载与延迟保存调度，握手验证切换、应用和回写顺序。本轮不构造控制器，不证明真实发生率或完整链。

无构建命令执行。后续仅负责人审核接缝等价、另派执行轮及独占 D 槽后，按 `../../RC3_G0.md` 原隔离命令，SUITE=`ProfilePreservationTests`；须预核 B/tmp 真实归属，TMPDIR 精确以 `/.build/g0/tmp` 结尾，草案 27–40 不回退系统目录，普通套件复用也需显式隔离根。无 B、无进程或窗口占用。回退即不集成草案与建议，保留 W 待核；G0 未完成，不自行恢复。
FROZEN AS-039-DEV-003 r1 d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147
