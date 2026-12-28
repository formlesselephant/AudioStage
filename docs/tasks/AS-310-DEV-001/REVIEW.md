# AS-310-DEV-001 r1 · A1a 离线验收

**范围**：[首批委托](BRIEF.md) `ccf473ad6447ab05496ecfe28fa1590fe351248d`。只模拟控制面，未挂接 AppController、AU、HAL、磁盘或真实用户资料。模型的 `protected` 是假宿主提供的核验结果，不会给设备放行。重启指从已提交字节重新创建会话，不是应用或系统重启。

## 现状与取舍

RC 4 `DeviceAudioProfile` 按设备收纳插件、空间参数和增益，`ProfileHandoff` 区分缺档与拒读，`AUStateStore` 用设备和插件找旧状态；`RoomRequest` 区分保留与清空、`RoomSelection` 已处理发布中的淡化。沿用 `SpatialMode` 和 `BRIRRoomTail`，不改旧存储或房间运行代码。新库用独立 ID 和修订保存插件字节、两套房间与尾长、布局和开关；只有上次成功关联按 UID 保存。每个请求和连接都重新标识，格式随连接绑定。`nil` 房间表示目标没有自选素材，是否保留、关停或替换实际引擎仍由 A1b 对照实际链决定。保存只接受当前票对应插件已试听的快照，不把插件替换当普通保存。

## 证据与裁决

主会话负责 INT、模型、切换、边界测试和最终裁决。T085 在 S 树交存储值类型，T086 在 V 树独立给出七项场景。两树仅新增本人文件，回复后停写，主会话带入 INT 并修订。T087/T088 分别复核事务和判据。

- 起始编译红只说明新类型尚不存在。实际第一轮运行发现空白 UID；随后 11 项中 3 项共 6 条断言失败，另含保存偷换插件与回调取消后仍生效。修正后 11/11 仍漏掉以下问题。
- T087 告警、T088 交叉指出：返回失败并不等于没写。补查取消时的关联、断连保存时的已存字节、内存修订与重建结果，12 项中 2 项共 4 条断言失败。停止合入，撤去可重入的外部写入回调；只允许提交前准备失败或取消。重新核实连接、票据和旧字节之后，同步更新内存检查点与档案，中间不调用外部代码。增加有效档正对照、未知版本、重复 ID、空键、损坏修订、悬空引用和旧会话覆盖新档的负对照。
- 修后 25 项通过。T089 独立核对更新后的五文件，确认提交区不再调用外部代码；指出两条漏检。补充修订 2 对过期基线 1 的同号覆盖、准备期间另一会话提交修订 2 的重启读回。隔离 INT Release 最终定向 **4 套 26 项通过**（新 15 项、既有 ProfileHandoff 和 RoomSelection 11 项），arm64 Release 构建通过。CLT 缺省链接搜索路径告警仍在，未影响构建。没有跑无过滤测试、实机、性能或消毒器。不以模拟重建证明真实文件原子替换或真实音量安全。

**裁决：Accepted，仅 A1a 离线范围。** T089 复读末次两项新增断言并确认覆盖。INT `bc50be1` 快进到开发树，核对 Sources、Tests 完全一致。LOAD-2 已结束，三树保留。实际插件与房间准备、原子落盘及迁移、旧格式兼容、真实设备回读和 UI 不在此次结论内。A1b 另批，先按计划做故障块和紧随块的离线验证。建议长期保留取消后对比原始字节与重建读回的判据。

## 复核定位

项目工作树根 `active/v310/AS-310-DEV-001-r1/.build/evidence/` 留原始日志，独立 `.build/tmp`、`CFFIXED_USER_HOME`；Swift 6.4.2。`swift test -c release -j 1 --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`，红测用 `--filter 'AudioStageTests\.Preset(Boundary|Session)Tests'`，最终用 `--filter 'AudioStageTests\.(Preset(Boundary|Session)|RoomSelection|ProfileHandoff)Tests'`。另执行 `swift build -c release --arch arm64 -j 1`。

| 日志 | SHA-256 |
|---|---|
| red-integrated.log | `32e93e073e396b8b6ae2a6a9032b4fdf1f3b08a0173690a5eee668a1732c04ed` |
| red-reentrant.log | `edd1a58862d8d54a9463607c70dfa6106e5c53dc0c76e6e0675f99d6d5ddcf94` |
| green-integrated.log | `d238313c3d1eb8354f6d276d1376561216a974cb7f7dfb0cdeaa9c937a33b4d0` |
| final.log | `a52ce2fd768d11b9485bb51f604829d4b1fb6c49234dc42ee8a67f15a5c834d4` |
| build.log | `813c98fb0b6f1c891b75fd84926f79b7d737b04cfee2f6019ecce2622a134b5a` |
