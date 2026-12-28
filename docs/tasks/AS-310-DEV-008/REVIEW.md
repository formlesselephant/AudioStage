# A1b.3 · 隔离持久化与迁移技术验收

2026-12-27 17:53 +08:00 · [范围](BRIEF.md) `79a2d20` → `3f688ac875558df7abeb6939ce8d6300fe75cf1c`，INT 快进开发树，5 源码、4 测试文件逐字节一致。原基线 154 项，INT Release、ASan、TSan 和开发树 Release 各 23 套 180 项通过，两树 arm64 Release 构建通过。T123–131 收口，技术验收通过。保留隔离树及证据；回退可反向提交工程增量，不重置工作区。未动日用 RC 4、个人配置、设备或正式 UI，未安装发布，停在 A1b.4 前。

## 验收依据与限制

- 目的：重启后找回正确的已存选择，而非自动切换、自动迁移或继承授权。T123 存储，T124 迁移，T125 磁盘故障，T126 迁移反例，T127 重启，T128 旧档语义与纠偏，T129 磁盘审查，T130 测试与隔离复核，T131 迁移审查。主会话负责宿主授权封装、存储与归档交界修正、测试补强、运行及集成；运行和提交未由第二人复跑。
- 仅合成旧 `deviceProfilesV2` JSON、显式 UID 与插件 ID 标注的 plist 副本、内存假 AU 与模拟 DAC。只读预览、显式整批导入、同名不合并、全局未归属单列；缺插件选择不等于显式 None。不迁移设备两项增益、静音、音量、放行；不改插件不透明内容或承诺响度不变。导入不改变 DAC 选择。无来源记录仍写 v1，有来源用 v2，来源版本不是架构版本。未扫描用户目录或验证真实升级。
- 磁盘写入以预先存在的专用本地目录为边界。先同步候选、回读、核验临时索引，持目录锁复验基线和目标，单次原子切换。可回退到前一完整版本，包括初始空档。当前损坏时仅能从完好索引显式只读提取已核验的上一档，不替换原件；索引缺失且存在遗孤、损坏或未知版本拒绝，不猜。隔离阶段保留历史文件，不自动清理。测试注入异常、权限拒绝和索引替换，不等同于断电或杀进程测试；目录同步尽力执行。
- 重建 checkpoint、假 AU 管理器及宿主，验证 48/44.1 kHz 两台模拟 DAC 必须重新连接、授予保护、申请和实际探测；失败静音且重开保留原关联。内存模拟回显和直接改选择不能写盘。对外部写入不主动监听：同进程发布或经校验观察到外部换代时撤销旧资格，跨进程仅合作写者锁内比较，不承诺实时通知。已测试无进程内通知的索引替换，不声称启动过第二进程。
- 反例：旧归档丢弃顶层及音色未知字段；规范等价却字节不同的 UID 能互取选择；初次导入的同长度错误指纹可被接受；无变化重应用挤掉旧回退点；另一个句柄观察到换代时播放实例仍放行。均已先复现后修复。修订 1 核原音色指纹，后续已编辑档不以原指纹覆盖；不重复切索引，不用名称代替身份。仍未验证修订 2 重开后重复导入、真正掉电恢复、真实插件和真机。

## 隔离运行证据

INT `.build/run-offline.sh`、`.build/evidence/filter`；每树 `.build/a1b-int-008/<模式>/evidence/`。`swift test -c release -j 1 --disable-xctest` 加 CLT Testing 插件路径及命名过滤，消毒器分别 `--sanitize address` / `--sanitize thread`。独立 scratch、TMPDIR、CFFIXED_USER_HOME、AS_PRESET_TEST_ROOT，每轮独立 UUID 子目录。无环境变量时磁盘测试不执行；本轮核对实际执行，非全目标。arm64 `swift build -c release -j 1 --arch arm64`。

| 树 / 日志 | SHA-256 |
|---|---|
| INT release/unknown-red | `b6aec627d768d3e8f6d158bf30324456f98535cf28184c70712d14e1d7f1140a` |
| INT release/identity-red | `fa28a29c5ca1bf8ceafcb895d22af3c8d59e187325d20227c66841273da7f87f` |
| INT release/rollback-red | `8be095d6be8cd93530057f7cf1aeebc4a8f8049c325147364000ba73bf862709` |
| INT release/observer-red | `ebeb30c9fb51e50de1c724916c7536e14b278d40a0911a7bbe51ab6fa72d36d5` |
| INT release/reviewed | `aaa81f46528d496763abdb76f306a4d3e2d3bdb15863c856313464a9c79bb7cb` |
| INT address/reviewed | `a3c79c27b0d2c893dd6f6617374b0bc3f203cbd9c4176b21480b9aafc181a9b6` |
| INT thread/reviewed | `23340ec27ba4347f7f00d7460c61c9d396b0e84dd783dbc3dcdb7e00120f5718` |
| INT release/reviewed-build | `6b6d6acd8fee22601400b966b0beefcd3dd069e7dbbc6037234138853ef49214` |
| 开发 release/reviewed | `5473ac7e7c2e21a2398c8915c8cba2c3ab503a17dda73c11a03d326095eea889` |
| 开发 release/reviewed-build | `672621b1f971488f1df0c467346548a37e89c0282754be843559146f52e9c573` |
