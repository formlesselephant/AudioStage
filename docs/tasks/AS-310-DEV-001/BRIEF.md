# AS-310-DEV-001 r1 · A1a 离线预设事务

AS-LEAD-01 · `42df393` 后用户「文档都记录好了之后就开始吧」，承接第一批：模拟同一 DAC 加载两副耳机的 EQ 和空间配置，反复切换、保存、取消、断连、重启，不串档、不丢已保存数据、失败不误放行。开发树 development/v3.9.0 先记账，首个文档提交为工作树共同基线，确切 SHA 随委托。不得接入实际应用生命周期、AU、音频设备、个人配置或安装。仅合成字节，假连接、假渲染回读；不承诺磁盘崩溃恢复、真实静音或真实插件。错误即停报，不修改旧档。

主会话唯一 INT 在 ../../active/v310/AS-310-DEV-001-r1 实现不可变模型、切换与合入，负责隔离构建和定向测试，最后串行带回指定新增文件。受托 S 存储轨、V 测试轨各自独立分支和树 AS-310-DEV-001-{S,V}-r1；仅读根 AGENTS、本任务书，各自新增文件和委托点名的材料。不得交叉读取、操作 Git、运行命令或再派工，只用 read/write/edit。各席在自己树只写委托中指定的新文件，不提交。最终答复即交稿和停写。独立评审另指名，先形成反例再看代码。全部子任务 LOAD-0；唯一 LOAD-2 为主会话在 INT 树隔离缓存、临时数据、限单作业的定向 Release 测试及构建，排斥重载时暂停。不运行无过滤测试。不得启动应用或改系统。集成前保留红绿证据、核实际差异及静态复审，验后不删树。

## r1 接口修正 · 取代下方 persist 注入

T087/T088 发现同步持久化回调可在取消后写入，INT 已有 4 条失败断言。仅调整离线接口：`PresetCheckpoint(bytes:)` 持有已提交字节，`try PresetSession(checkpoint:prepareWrite:)` 从中解码；可失败的准备与取消在提交前，最后再次核身份和旧字节，无回调区同步发布。原合约中保存/切换的结果不放宽；不宣称真实磁盘持久化。下文保留初始委托。

## 共用接口 · Swift 6，内部类型

- `HeadphoneSound: Codable, Equatable, Sendable` 初始化 `HeadphoneSound(pluginID: String?, state: Data?, musicRoom: String?, atmosRoom: String?, musicTail: BRIRRoomTail, atmosTail: BRIRRoomTail, layout: SpatialMode, focus: Bool, wide: Bool)`，只读同名字段。`state` 为假插件字节；None 两项均 nil。`HeadphonePreset: Codable, Equatable, Sendable` 用 `init(id: UUID, name: String, revision: UInt64, sound: HeadphoneSound)`，同名只读字段及 `isValid: Bool`。修订从 1 开始。没有增益、设备授权字段。
- S 提供 `PresetArchive` 值类型。`init()` 空库；`init(data: Data) throws` 拒绝损坏、未知版本、重复 ID、空键、无效预设、悬空引用；`func encoded() throws -> Data`；`func preset(_ id: UUID) -> HeadphonePreset?`、`func selection(for uid: String) -> UUID?`。`mutating func save(_ preset: HeadphonePreset, replacing: UInt64?) throws` nil 仅新建，否则旧修订必须相等且新修订恰好 +1；`mutating func select(_ id: UUID, for uid: String) throws`。失败原值不变。只处理数据，不负责 IO，未知字段支持与旧档迁移 A1b。
- INT 提供 `@MainActor final class PresetSession`，`init(archive: PresetArchive, persist: @escaping (Data) throws -> Void)`，持久化依赖为同步原子替换，失败必须保留原数据。`connect(uid: String, rate: Double, channels: Int)` 每次生成新连接，`disconnect()`，`request(_ id: UUID) -> PresetTicket?`、`cancel()`、`commit(_ ticket: PresetTicket, rendered: HeadphoneSound, protected: Bool) -> Bool`、`save(_ sound: HeadphoneSound, for ticket: PresetTicket) -> Bool`。`applied: HeadphonePreset?` 是生效结果，`archive: PresetArchive` 只读。请求撤销旧生效，取消不恢复，当前回读错误、无保护、写失败均拒绝且不允许旧票重新提交；过期结果不干扰更新的请求。成功应用才记关联，save 为已应用票上的手动保存，更新修订并使旧票失效；非当前票不得写。对同 UID 重连、同预设重选均有效。仅控制面模型，不是 RT 授权接口。
