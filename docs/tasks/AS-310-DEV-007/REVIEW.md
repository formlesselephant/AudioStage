# A1b.2 · 离线宿主技术验收

2026-12-27 17:13 +08:00 · [范围](BRIEF.md) `8d489e9` → `8fb8f4408282a638f165e0ffcc6ad1feea6950a6`，INT 快进开发树，7 源码、3 测试文件逐字节一致。通过离线范围，仅本地提交；如需撤回，反向提交工程增量，不重置用户工作区。保留 `active/v310/AS-310-DEV-007-{D,V,M,L,INT}-r1` 与证据。T114–122 交付停写，告警收口。未动 RC 4、日用入口、个人素材、安装和发布。

## 结果与纠偏

- T114 实现，T115 独立 AU 反例，T116 房间和组合处理，T117 读者风险，T118 定向准入，T119 回调阻塞，T120 独立复算，T121 DSP 及范围纠偏、T122 所有权，后二者复审最终版。主会话修正接口和断言、解决测试类型推断及 Atomic 宏编译问题、修订宿主、运行与集成；无第二人独立执行日志、瞬时注入或提交复验。
- 旧模拟 `handoff` 可以回显参数，零次 AU 调用仍提交。反例留 INT `.build/evidence/echo-red.swift`；旧接口仍用于隔离模拟，不宣称已修正旧接口。新 `PresetRenderHost` 私持会话，不接收测试回显。通过正式协调器的离线入口、假硬件、真实 `processIO` 探测，检查 Wet 完成、路由、房间绑定、AU 执行状态及有限 PCM；写入前再核授权。实际回调持图到退出，撤权拒收在途缓冲，排空前不换图。准备失败保留旧资源但不授予播放。
- 目标是正确换耳机，不是要求每次探测都出声。固定窗口非零判据误拒零增益，红测后删除；保留合法静音与 AU 报错、未渲染的区分。遵守用户 AU 责任边界，不推断契约合法插件的内部意图。测试验证双房间同时乘 0.5 增益、布局与 Focus/Wide、None、坏房间、故障及紧随块静音、48→44.1 kHz 换端、写入拒绝和恢复。模拟 DAC 固定双声道，具名自定义 Atmos 才允许 12 声道输入；缺 Music 的内建 Surround 拒绝，不加载 Apple 空间组件。
- 两位复核者发现交付前晚取消只清返回数组。INT 临时注入：48 kHz 稳态后末样本 0.375，在 DSP 返回后、最终检查前取消，旧逻辑下一零块峰值非零且仍 applied；修正后同一输入两项均通过。只撤销原票据，整图退役。`.build/evidence/late/{red,green,injected}.swift` 留原始对照，临时注入未提交。常驻测试验证在途取消与显式撤权两种路径，不将其误记为精确命中该窗口。
- 保留宿主主动保护，不增加通用响度判据。同步试渲染会延迟排队的主线程操作，假 AU 须履行清历史合同；未验证长尾首块、真实 IOProc 时限、真实插件、真实设备、磁盘或 UI。不能直接把同步探测搬到日用入口。A1b.3 仅建议先在隔离副本做持久化和迁移失败恢复，尚未获批。

## 运行证据

两树 `.build/a1b-int-007/<模式>/evidence/`；INT `.build/run-offline.sh` 与 `.build/evidence/filter` 留参数，独立 TMPDIR、CFFIXED_USER_HOME、scratch，Release 单作业、禁 XCTest，Swift Testing 按名称过滤。基线 101 + 43，最终 INT Release、ASan、TSan 及开发树 Release 各 19 套 154 项通过；两树 arm64 Release build 通过，CLT 搜索路径警告不作消除声明。不是全量测试。10 项新宿主测试重复 10 轮通过，首次批命令在第 9 轮构建中达到 240 秒总时限，确认无遗留任务后补跑 9b 与 10，未将中断轮计入。现场约 36 分钟，含构建与复核。

| 日志 | SHA-256 |
|---|---|
| INT release/echo-red | `85eef12b78b160e5e027f3837b698195684089a534d828db11939ab40bf5cd54` |
| INT release/silent-red | `57dc5572fe51d39b1353392ce71887235a9541d12a3b2b907f5955ed4e6be714` |
| INT release/late-red | `58ddf71e44434f189a415c0faba19223b23f7d363017a2605086d6ebcf0cd182` |
| INT release/late-green | `9a8c72e9bcb9286918ae98e1ae14b8d721d000be592884fc6c2babe726336ea7` |
| INT release/final | `c24782c8782af5adb815c764bf63360aa14e4fcd75c082ca0497852413b45d75` |
| INT address/final | `f20a560cb5b1a30d673f9ba2872a1780c62372a944b4d2dabda8c5211a19ac4b` |
| INT thread/final | `f80fd96a936d347dfe9e5a835ce38456966ab6e46902db783255ea6fd7b5c4d1` |
| INT release/final-build | `05e7c0b17d90838b30f46176c326ce4dad835be1e7d4ea4e94a6b18c22f29c08` |
| 开发 release/final | `6b401583e54c920754fde871200c6baf340a29ae3f73f49fe8b67950acb540a9` |
| 开发 release/final-build | `fd9b50cad89b5de4981153d84899972721c59201450ec7162b62773208b2f197` |
