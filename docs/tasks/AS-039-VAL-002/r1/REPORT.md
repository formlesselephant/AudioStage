# AS-039-VAL-002 r1 · 原件保护

**E3，本轮合成反例复现，不是产品通过。** 13 种序列各独立初态两次，26/26 到达末步，无丢样。唯一旧 blob 双写失败后丢失；单条坏档牵连另一 UID；有效设备文件瞬时读错后可被工厂态覆盖。另见旧全局态归属随重试顺序变化。仅验证这些调用条件，不推断真实发生率。独立预期先记于 [STATUS](STATUS.md)，非盲，测试仅查两份允许文件中相关名称，未执行。

## 原始观测

下列为 `storage/out/events.txt` 行号，两段各 1 次，均 2/2 一致。摘要为长度:FNV-1a64，S=`54:6985223323d24387` 即二进制 plist `{s:saved}`，F=`56:b401bdd19ae04a1c` 即 `{s:factory}`。快照列为阶段、返回或单元值、旧键、标志、全局、A、B，`-` 为未取到，写位 1 全局、2 设备。独立用 Python plistlib 解读最终 22 个文件、json 解读事件中合法原文，并比较正常 B 全字段；不单凭摘要判等。

### M/X · 迁移

唯一输入 `AudioStage.pluginState.P=S`，`AudioStage.perDeviceStateMigrated.P` 初缺。每步仅传键值快照与同一场景目录，重建 Memory 和 AUStateStore。前两步维持故障，后两步解除；M 顺序 A A A B，X 为 A A B A。预期无可靠副本不删除、不误标；首返不能替代复开，A 先申请后 B 不应接走状态。

|全局/设备|首步及复开、解除后结果|证据|
|---|---|---|
|成功/成功|全局落盘后删键，设备落盘置 true；S/S/S/nil，两文件 S，未复现丢失|1–16、172–187|
|失败/成功|设备 S 后置 true 删键；S/S/S/nil，仅 A 有 S，未复现丢失|43–57、214–228|
|成功/失败，A 先恢复|全局 S 后删键，前两次未标；S/S/S/nil，第三步 A 落盘置 true，未复现丢失|76–97、247–268|
|成功/失败，B 先恢复|同样前两步；第三步 B 写 S 并置 true，随后 A nil。全局仍有 S，非物理丢失；B 取得的是全局旧态，非读取 A 的设备文件|98–119、269–290，首次归属改变 114–117、285–288|
|失败/失败|两写报错，**144、315 删除唯一键**，首返 S、无标无文件；复开 148、319 置 true 返回 nil；解除后 A/B 都 nil，未恢复|138–153、309–324|

E2 边界：AUStateStore 73–91 先设备后按插件标志回落；94–112 全局写成功才删除，但 83 又进 41–64，55–57 仅成功置标，63 无条件删键。双失败第一次没有误标；是下次 86 才标。X 证明顺序依赖，不证明旧 blob 编码了原属 UID。

### J · 档案

`AudioStage.deviceProfilesV2`；A、B 均启用，初始无活动 UID、无插件，停止可配置。每阶段以新 Memory 和 PreferencesStore 复读 A/B；99 表示 nil。预期只更新 A，损坏不得当缺失覆盖。JSON 字段顺序可变，按原字节及解码语义分别判断。

|输入|apply 后 → selectOutputGainDB(-4) 后|证据|
|---|---|---|
|正常 A -2、B -6|399:cacd94af70d1b55c 原样 → -4/-6，B 完整，未复现|17–32、188–203|
|仅 A 增益为字符串 bad，B -6，合法 JSON|402:1bb2d7c4c2ac8a5e 整表读 nil；**61、232 写成仅 A 0**，194 字节 → 仅 A -4，195 字节；B 原文消失|58–65、229–236|
|仅 `{`|1:af63f64c860218ba → **123、294 首次覆盖**为仅 A 0 → 仅 A -4|120–127、291–298|
|键缺失|新建仅 A 0 → 仅 A -4，无原件可丢|154–161、325–332|

E2：PreferencesStore 613–620 将解码失败与缺失都返回空表；AppController 587–588 在 apply 内即调用 559–567，PreferencesStore 577–584 再读空表后写回。404–410 增益保存不是首次破坏点。正常路径 595 只应用活动偏好。

### D · 已迁移设备

插件 P 标志 true，无全局态，假单元起值 initial，工厂 F。预期正常恢复 S，缺失允许 F，错误不应毁原件。每次复开重建单元、管理器、存储与内存表。

|输入|restore 时磁盘 → save 后 → 复开|证据|
|---|---|---|
|S 正常|S → S → saved，未复现|33–42、204–213|
|S 首读抛错一次|68、239 命中；单元 factory 但文件仍 S → **70、241 写 F** → factory|66–75、237–246|
|损坏 `bad`|3:391e19133920b8 仍在 → **132、303 写 F** → factory|128–137、299–308|
|缺文件|缺失 → 新建 F → factory，无原件可丢|162–171、333–342|

E2：AUPluginManager 147–164 置待恢复再清除，283–290 经 AUStateStore 73–89、114–121 读 nil 后取工厂态。恢复本身未覆盖；显式调用 226–234 后才经 41–64 写回。未证明真实宿主必然触发保存。

## 复核与差异

开发树 development/v3.9.0，固定对象见末行；commit、Sources/Tests 树、plist 对象均对上共同规则，源码模板 3.8.0/1；限定路径 HEAD 差异和工作区、索引状态前后为空。R=`/private/tmp/AS-039-VAL-002-r1-44316a7`，G=`storage`，D=R/G。独占 0700，原始导出按[执行合同](../../VAL_EXECUTION.md)逐项 git show 再 cmp；下列依拼接顺序为相对 Sources/AudioStage 的文件、闭区间、原件 SHA-256：

- AU/AUStateStore.swift 1–12、显式 init 仅赋 defaults 与非可选 stateDirectoryURL、41–166；`7bf91cd4010fd9d0a37ebcb530060d30c125efde108a994ae63bed1814488be2`
- Audio/BRIRLibrary.swift 6–11 闭合枚举；`bcb0356709e1a072ac28ad0435dff686cb11fba363f278f59ce55cd1ca1d823e`
- Persistence/PreferencesStore.swift 3–34,72–162,164,173–175,185–192,194–195,197–218,399–495,509–535,550–561,573–620 闭合类；`94eec05adf634aa5605b784c5f0edef7e8fd1b4982892cf9f4f4df30e2dfdf90`
- AU/AUPluginManager.swift 147–164,226–234,283–290 包入 extension Manager；`6faea803a3271738b47cae5da1d493a8d94d1dbb3c1757638ca1b68736438a61`
- App/AppController.swift 404–410,552–627 包入 extension Controller；`be8e8b8833130f00b6493930746a7058a967827f3913a876545dacd00cd7f597`

UnderTest 全部替换：去 `private `，`UserDefaults = .standard` 和 `UserDefaults` 换 Memory；115 的 `Data(contentsOf: url)` 换 `defaults.read(url)`，130 的 `data.write(to: url, options: .atomic)` 换 `defaults.write(data,url)`；原目录创建、路径、标志、删除、判定与序列化不变。夹具均同步 MainActor，Memory 用 `[String:Any]`，get 按类型取值，缺 bool/float 为 false/0，set/remove 直接写删并打印。假 AUAudioUnit 仅 fullState，任务 nil、恢复标志初 false，空插件列表、非显式 none；管线仅接收值，刷新空操作，设备查询、窗口、取消及切插件等非目标调用 fatalError。无真实默认参数或析构回落。

最小重建核心（每轮 r=1,2，n=0...3，目录名为组字母+r+n；X 仅 n=2；每步按上表快照）：

```swift
func read(_ u:URL)throws->Data {
    if first { first=false; throw Fault.io }
    return try Data(contentsOf:u)
}
func write(_ d:Data,_ u:URL)throws {
    if fail & (u.path.contains("/Devices/") ? 2:1) != 0 { throw Fault.io }
    try d.write(to:u,options:.atomic)
}
// M/X: values 初为唯一旧键，root 为固定 state 下独立场景
for (i,id) in order.enumerated() {
    let m=Memory(values); m.fail=i<2 ? n:0
    let s=AUStateStore(defaults:m,stateDirectoryURL:root)
    let x=s.loadState(forPluginID:"P",deviceUID:id); snap(s,"step",x); values=m.v
}
// J: n 按表顺序，前两种 JSONSerialization.sortedKeys；两条均 nearfield、wide true、center false、music control、atmos full、atmosGain zero，可选字段省略
c.applyDeviceProfileIfNeeded(for:"A"); view("apply"); c.selectOutputGainDB(-4); view("gain")
// D: 直接在原 deviceStateFileURL 写指定初态或留空；仅首轮 n=1 设 first=true
// 每轮绑定假单元及描述符 P，第二轮只恢复
a.setActiveDeviceUID("A"); a.applyPendingDeviceStateIfNeeded()
if i==0 { a.saveCurrentStateNow() }
```

LOAD-2 A，按执行合同唯一动态命令逐步执行：xcrun macosx SDK，D 内 env -i 独立 home/tmp/cache，swiftc -parse-as-library -swift-version 6 -O -j 1、arm64-apple-macosx26.0、三源顺序如下；nm -u、otool -L 核 Foundation 序列化、URL/Data 与建目录、Swift/系统运行时，IOKit/XPC 仅弱链接 overlay，无设备、配置、进程业务入口。参数严格限定 `storage` 和 D/state，env -i 前台一次 `"$D/out/probe" "$G" "$D/state" > "$D/out/events.txt"`，343 END。无编译失败、重跑、后台任务或屏障。R 留待负责人验收后另确认。未覆盖真实 defaults 同步、真实 AU/设备、Wet、并发、崩溃或其他迁移输入；复开为对象重建，不是系统重启。

SHA-256：

```text
cb9c980f77f5cacde63bb2f698939bd14268eacda656638e122293aaac393e30 src/UnderTest.swift
9fa3443e5c3cf872dfc947a85f1df241c4c9d8f2640fbaa09e30b943be70fe80 src/Fakes.swift
bd7b944e18f74c3e0c474329d8062ae65faeae336444035871374307fb286a13 src/Probe.swift
258d8902953ed96cee0899c50a4be2a15aa25e7804a31281c4d961592c0810b8 out/probe
2b850ef06995e1ae2a13b9962f8862e0921399f2410181daa95c545bddbe3ff3 out/events.txt
```

FROZEN AS-039-VAL-002 r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af
