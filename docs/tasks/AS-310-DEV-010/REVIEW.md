# A1b.4b · 原生预设管理与异常恢复隔离验收

2026-12-27 19:44 +08:00 · [范围](BRIEF.md) `988de62` → `140232ab6f7e1e8ba807ddb4d0188d0b015df0d9`，INT 快进开发树，11 源码、4 测试文件逐字节一致。基线 199 项；INT Release、ASan、TSan 与开发树 Release 各 29 套 221 项通过，两树 arm64 Release 构建通过。另在最终冲突修正前做 5 轮竞争及故障验证，每轮 4 项通过。T142–153 收口。回退可反向提交工程增量，不重置工作区；停在 A1b.5 前。

复审补测：同 ID 竞争修订后恢复草稿，原地保存被拒，原先另存也被拒。现仅在同一 DAC 仍关联原 ID 时允许用户明确另存，重新验证后写原草稿为新 ID、修订 1，不覆盖竞争版本。真实断连状态可遮住请求变化提示；未归属 AU 的只读行尚未对规范等价 UID 做消歧。

## 验收范围

- T142 事务、T143 原生入口、T144 归档判据、T145 磁盘与多 DAC 故障、T146 资源诊断、T147 整链缺口、T148 生命周期、T149 命令与资源测试、T150 归档独审、T151 诊断及判据审查、T152 授权独审、T153 原生呈现独审。主会话完成接缝编译修正、提交代次与共享防护、重载保稿、失败提示和反例补强，构建、运行、提交未由第二人复跑。
- 注入的 Headphones → Manage Presets… 复用原生弹层，浏览不应用。新建明确无 EQ，复制新 ID，改名和历史恢复保留 ID、追加修订。归档按 UID 全集一次解绑，不改绑；恢复不重建旧关联。单项历史不调用全库 rollback。v1/v2 可读，出现历史或归档才写 v3；不虚构旧档缺失的历史。迁移只读预览注入的合成副本，手选、未归属与阻塞分开，来源重试不重复导入。
- 反例：在索引切换前把模拟设备或采样率切走又切回，原本仍会提交；通用更新可绕过共享范围；竞争后原本有草稿就无法重载。这些反例先红后绿。现核宿主与格式代次、确认范围和存储基线，显式重载保留草稿原始基准，不自动合并、不恢复播放资格。设备或源修订不匹配不能强写。独立包装不得绕开主控制器的草稿和在途请求。管理动作不授予播放资格。
- 只验证隔离假 AU、合成数据、离线 PCM、未加载视图的呈现和命令入口。无应用启动、可见 UI、实机、放音、个人配置、真实迁移、安装或发布。注入器能明确识别缺插件、缺 Music/Atmos 房间、资源无效；未知读取错误保守提示，不靠字符串猜故障，不自动退为 None。

## 整链缺口 · 未启动后续开发

1. 日用面板仍须打通 Source、Headphones、Stage、Output Gain 连续操作；保留已有来源、双房间编辑目标和 Atmos 能力。未验可见布局、长列表、键盘、读屏或 Monitor 实际信号。
2. Stage、真实 AU 编辑器、库与快选还须共用试听草稿、撤销、退出决议；菜单、右键、键盘及窗口统一执行端保护。需另验同 UID 重连、过期手势、两项增益隔离、固定音量放行和首次信号检查；未验证真实 None/ZL EQ 或去掉负前级的完整日用路径。
3. 真实旧档迁移及回退、真实 BRIR 加载器的精确错误映射另核。长期保存每次完整快照及历史会累积空间，日用前需评估容量及保留策略，不在本批清理；不承诺断电耐久、跨进程即时通知或冲突自动合并。

## 证据

INT `.build/run-offline.sh`、`.build/evidence/filter`；每树 `.build/a1b-int-010/<模式>/evidence/`。单作业 Release，禁 XCTest，CLT Testing 插件，按名称过滤，ASan / TSan 分开。每树独立 scratch、TMPDIR、CFFIXED_USER_HOME，沿用测试白名单 `.build/a1b-int-008/<模式>/fixtures/010-<轮次>` 新建目录及 UUID 子目录。非全目标。

| 日志 | SHA-256 |
|---|---|
| INT release/owner-red | `88b2f4596b45edd56195c76b8dee7772ded818376a007dc9ff6635d7b8dba65c` |
| INT release/conflict-red | `84ee4b19ec20ea161badabc4abdbbbcc5cf1924d077708fede68215cb545f178` |
| INT release/fork-red | `3079348a9cc3ec8eb61807578dae8e5062e7b1a12f70d78dcf7fcf4b2174a13f` |
| INT release/final | `32ac3607a26995b2e845c34f1d951144ca1358fad1b28395bbc29304a4fdeeff` |
| INT address/final | `ed652dd9f946f4274febb7cafed93df8ee9937173f24c78d710b93fa3f808fcc` |
| INT thread/final | `f08582bfd0f99b5ae92f7859578b481d9937a7ca23f6207ecd31049b787ff777` |
| INT release/final-build | `3b97df1e7c91453ce03ff44a5ee587c4c318cfdc215d5a02c8d48a6998b09360` |
| 开发 release/final | `e38c78968fd2a47d0782a5b47eaa0c8fda6dd947ea9cd95ca909bb035ca88e99` |
| 开发 release/final-build | `f8f1e0cfa47a5e23e83053e28380b21861483f2a26cfa010d50b0e0869ea12a2` |
