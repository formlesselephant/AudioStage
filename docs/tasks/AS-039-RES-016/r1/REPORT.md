# AS-039-RES-016 r1 · 隔离与存储接缝独立复核

**E2，本轮静态推导。** 注入差异没有改写两条丢档路径。阻碍把测试当作验收依据的是：晚到路由可用无效记录过关，档案用整表字节不变代替保存契约，迁移混合了所有权、介质策略与恢复 IO。以下“必须修”指证据缺陷或基线风险，不是批准生产修改。未读旧结论；先按 C 两存储及包登记判据，后读夹具和增量。

## 身份与方法

D `development/v3.9.0` HEAD `58864582b70764a8e8d0a6b9343a6db02f8a04e5`。基线到 HEAD、索引、工作区限定 Sources/Tests/Scripts/Tools/Resources/Package.swift 差异为空。D 中 `git --no-optional-locks` 配合 `show -s --format='%H %P'`、`diff --raw --no-abbrev 父 子`、`ls-tree`、`show 对象:路径 | nl -ba` 和两存储 diff；下表每行单父、全部增量，文件均 100644。S=Sources/AudioStage，T=Tests/AudioStageTests，表中省 .swift。

|子对象|父|路径与新 blob|
|---|---|---|
|C `717149b7f4c4d73fcec53e1f54248f88bdb13787`|`4cb1a1b22c89e5ed9cce7bf2754654192d2edae8`|A T/IsolatedFixture `bf6c7d3d5ea89871dcda0a8cd4d89dbb01399d86`|
|I `d712972e92f5f924293ccf4dd699e929d9fd6b46`|C|M S/Persistence/PreferencesStore `79306a80fcdd32cd630f36958df343a2efb30661`；M S/AU/AUStateStore `7b7998a243294f53966affccd0436f58af085cd6`|
|P `392499dc2cf039912a595b54871a1ec148cb6feb`|I|A T/ProfilePreservationTests `91c779ae752ec5a9896b5d295f59e488eb19afb5`|
|R `c4e2436188dc79be1c4808b54562a15b9f43b2d7`|C|A T/LateRouteClaimTests `f78bc25a71c300aa7106c8859f2ea4fa48edbff8`|

C Sources `2e0a42f0eb281ba95921d8713c0eedb630608661`、Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`、模板 `d3ecfcbe06973b28dc9c009ec4c7bc08c089ce07` 匹配。C Package.swift:1–34 为 Swift tools 6.0、macOS 26、测试依赖同包可执行目标；P 依赖 I，R 不依赖 I。分母是设计枚举而非通过数：4 条边、2 存储、1 夹具、4 个测试方法，执行 0 次，无退出码或运行日志。

## 必须修 · 基线风险与判据分开

1. **失败后删除唯一副本。** C AUStateStore:41–64、124–134，合法字典通过序列化后，设备写成功才设迁移位，全局写忽略 Bool，两路都删旧 blob；创建目录或原子写抛错都变 false。反证：非法 plist 提前返回不删；94–111 单独读全局只在写成后删。真正的嵌套路径是 73–91 首次设备读取 → 全局读取即使落盘失败也返回字典 → 再调 saveState → 两写都失败仍删，首次返回 A 不等于持久化。若仅 Devices 被挡，全局副本仍在、位未设；解除后 B 先读可领取 A，A 先读则可正常恢复。没有证据表明此时必丢字节，风险是错属。反之无可读旧值时 86 也设位，位真不证明设备文件存在。
2. **坏成员使整表退为空。** C PreferencesStore:130–158、573–584、613–620，非可选 Float 类型错使字典解码失败，与缺键同返空；非空 UID 加入后若编码成功，以单项覆盖旧表。空 UID 或新值不可编码不写，不能当保全证明。234–243 还可由首次 knownDeviceUIDs 读取固化缺项快照，非本测试覆盖。P:130–171 只写已坏 A；162 要求字节相等，允许一律拒写坏表，却排除保全 B 后合法替换 A 或仅重排 JSON。须先区分整表拒写与局部修复策略；至少独立核旧成员及新写去向，不能以字节不同单判丢档。
3. **晚到判据既可能漏报也可能误报。** R:25–46、127–158，第二次 pending 取样返回 P 前已把实际 UID 改为 V；两个旧样本只在最终汇总，可能跨到 restart。首轮若仍 P 且 pending，已删记录也不检查；若最终 P，失败、残留或错事务均不检查。V 分支仅排除 preparing，任意未知 phase 加同 UUID、两次 false 可过，甚至永久不可恢复。反向，激活后立即安全回滚而未留下 claim、或保守保留明确可恢复的不同阶段，现有约束未必适用。应逐阶段快照 pending、实际 UID、写入、事务及可恢复状态；将已接受但未确认与明确拒绝分开，在落定后验证恢复或可重试证据，确认完成后核清理与幂等。允许阶段需以正式语义确定，不能从测试反推。未授权读路由实现，不能断言其实际分支。

## 集成前补 · 可证伪矩阵

以下为最小建议，不是执行记录。顺序：独立正控 → 证明触发 → 记录破坏点 → 解除阻挡 → 新实例恢复；任一步异常单列，不能把整方法失败计作目标红测。

|入口与设计分母|有效证据、反例与最小补强|
|---|---|
|P:36–52 control，两个 AU 方法共 6 个参数组合各先一次|Missing 用另一个键；迁移后立即 updated 再重开，可掩盖首次只返回内存未写。更新前先独立读设备 plist 和重开；另补 nil 全局直接保存正控。|
|P:54–94 failedMigrationPreservesFirstOwner，双阻/仅设备阻 × AB/BA × 2 新根 = 8|62–72 marker 保持，75–78 区分全局与 blob；双阻先看唯一副本，单阻 BA 看错领，AB 是恢复对照。要求首次必返 A、全局必在 P.plist 且二进制完全相同、迁移位指定时点均锁定策略；安全延迟、保留 blob 或等价重编码需另判。先明确首次归属何时生效。解除后分别核 A/B 文件、旧源与位；全局读取异常或重试写失败不能归为错领。|
|P:96–118 failedExplicitSaveRetainsOnlyBlob，全局/设备 × 2 = 4|合法 replacement、States 普通文件与原 blob 可直接区分删除；但“不执行保存”也能保留，113 同实例读 A 可仅返回旧内存值。补写尝试和失败位置、重开后核持久副本与位；另测成功覆盖，区分旧值保全与新值已保存。|
|P:120–171 damagedTableSurvivesWriteToA，坏 A/双坏 × 2 = 4，另有 2 组好表对照|JSONSerialization 与 B 原始字典比较独立于业务 getter；但 currentSettingsProfile、Codable、try? decode 同源，构造偏差或其他解码错可伪装目标。独立固定字段及哨兵、核类型错路径。补仅坏 B 写好 A、混合表新增 C、空表首存与正常表追加 C，分别核旧 A/B、未知字段、C 内容与重开；损坏时若拒写，须能辨认拒绝，不把静默丢弃新档当成功。|
|R:72–126 lateClaimMustNotLoseRecoveryEvidence，5 个前置场景|同步核恢复与重开，但第二次可能代做第一次清理；第三方 T 不抢、手动 V 无日志不动均有写轨迹；preparing 捕获通用 fileNoSuchFile，但另有 attempts、未接受和事务佐证，补专属拒绝标记；reappearing 最终总次数不证明首次因 missing 拒绝，分步核拒绝事件和同事务。精确阶段名与重试次数属兼容约束，非天然安全条件。|
|R:127–158 同方法 2 新根|failed、reason、claim 主要打印，未证明激活错误源；允许成功确认路径合理，不能硬要求抛错。区分假输出事件与 journal IO：49–58 仅 ENOENT 当缺失，其余读错抛出；restore 的 false 本身不能定位原因。补每步错误来源及延迟落定独立触发，避免读取次数决定是否触发；前置抛错会截断余下场景。|

最小接缝：沿用 values 与显式 URL，内存替身加键操作顺序观察；必要时仅在 AU 写边界观察目的地、创建/写阶段与结果，保留真实序列化。普通文件挡住父目录，不能声称已触发原子替换失败。路由用现有 Output 记录拒绝原因和分步快照，独立 journal 解码核已知状态。非目标 IO、前置、清理或未触发均单列无效，不用后续连锁失败重复计数。

## 可接受及反证 · 接缝与根目录

- C PreferencesStore:160–203 → I:160–177、189、215–223，final 类原默认标签转 convenience，仍传同一 defaults 与 0.66，指定初始化器保留范围前置；C AU:3–24 → I:3–29 旧入口与 nil 后备目录未变，新入口强制 URL。两类及 StoreValues 均 MainActor，AnyObject 引用经过 existential，未见新增异步、捕错、重试或跨 actor 传递。显式 values 不经过 .standard，AU 新入口不求用户目录；旧入口只注入目录或只注入 defaults 仍不够。新增重载可能影响未限定 init 引用，未核外部调用或编译。
- I PreferencesStore:161–174 直接让 UserDefaults 满足协议，保留 object/data/string/stringArray/bool/float、remove、Bool/Float/Any? 三种 set。C:212、323、533、582 和 AU:30、56 的数组、字符串、Data 走 Any?，布尔和 Float 有精确重载；未见改为统一装箱或错误吞并。P:5–18 是同步强转字典，适合本组 Data/Bool，不模拟域搜索、类型转换、跨进程可见性、持久失败或系统异常。协议见证、SDK 隔离兼容和动态行为不能由 diff 证明。
- C IsolatedFixture:8–15、35–54，显式 AUDIOSTAGE_TEST_TMP 必须绝对、等于 TMPDIR 且 URL 路径往返一致，不合格不回退；仅设 TMPDIR 仍走普通 SwiftPM 分支，先解析系统临时目录链接再验目标，不保证原路径无链接。两路验解析路径、lstat、目录、本人、无组/其他写；父级并非强制 0700，未逐祖先核归属、ACL 或限定在构建树。受控前提是启动者另核私有稳定父链、无并发替换。UUID mkdir 排他、同设备、子权限低九位 0700。普通文件作父会拒绝；P:26–29、62–80、104–112 的 States/Devices 是独占根内故意创建的普通文件，非链接，非根本身；URL 的 isDirectory 标记不是文件类型证明。
- 18–33、47–54：body 返回或抛错均 defer，复核设备和 inode，递归只处理同设备同属主目录、单链接普通文件，遇异常类型拒删；清理失败记 Issue，可能部分清理，不能算目标失败。mkdir 成功至 defer 安装前若 48–49 抛错会残留，宜记录并仅在身份可证时收尾。路径检查与使用分离，未防同用户并发替换、body 内链接访问或异常退出；P 主动 removeItem 也只先读 marker，不等于身份核验。上述受控前提外不可作安全沙箱承诺，不建议盲删残留。

LOAD-0，未编译、运行、导出、访问其他工作树、真实数据、设备或构造链接；无计算窗口、后台任务和待清理根。仅本人两份交接，未集成；不采纳即保留原基线，后续需负责人另行核验授权。

FROZEN AS-039-RES-016 r1 717149b7f4c4d73fcec53e1f54248f88bdb13787
