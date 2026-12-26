# RC 3 · G2 集成与 G3 离线验证 · 2026-12-26

AS-LEAD-01，D `development/v3.9.0` 起点 `8cf25ff`。[任务约定](RC3_G2.md)。用户同意加速，必要工程检查保留，长时间观察与日用重叠。以下为本地可回退的离线工程增量，不是签字交付。各工作树与失败证据保留。控制器和协调器串行整合，由未参与对应实现的 T032、T033、T034 复核。生产归属与冻结指纹以工程提交和各报告为准。

## 反例和复核

- [044](AS-039-DEV-044/r1/REPORT.md) T026：旧选择接点补丁 SHA256 `83894374…` 本地保留。隔离树 `../../active/g2/AS-039-INT-044-red/.build/evidence/au-red.log` 44 条失败。指定缺失保请求、拒绝未校准 Wet；None、切率、反选和重试测请求持久化、调用与双耳输出。集成时两处冲突采用 AU 宿主抽取，改接单一房间队列。T033 / [051](AS-039-AUD-051/BRIEF.md) 指出旧实例保活不等于放行；拒解绑时的期望改为保留对象且零调用、零输出。撤权、限幅器、Bypass 先后 6、2 条失败，首回调清零，r3 复核通过。
- [045](AS-039-DEV-045/r1/REPORT.md) T027：切换跨块前缀及过期历史 122 条失败；入口掩码及短延时持续推进，独立时轴与自然尾对照。近场增加有限的短延时运算，不宣称零开销。[046](AS-039-DEV-046/r1/REPORT.md) T028：保留解码接点但未接校验时 9 条失败；按用途核保留能量、折叠去向和共用缓存，保单耳和有效稀疏。[047](AS-039-DEV-047/r1/REPORT.md) T029：分拉时窗、错误容量、上块尾 46 条失败；T032 / [050](AS-039-AUD-050/BRIEF.md) 补重叠预检和绝对位置，重叠先红 5 条，r2 通过。物理背衬足够的合成缓冲区，不以越界探测真插件。
- 主会话 P07：模式与队列接点红 4 条、真实协调器假 HAL 红 2 条。双链先建后交，已发布的淡化收尾后按实际槽位重算；Off 不隐式启用。T034 / [052](AS-039-AUD-052/BRIEF.md) 指出重建 Tap 提前清旧、布局早存、取消与旧名误报；延后到归属确认再存，仅已发布淡化屏蔽取消，r3 通过。真实控制器事件顺序为静态复核，非真机结论。
- [048](AS-039-VAL-048/BRIEF.md) T030 核 13 项非隔离；[049](AS-039-DEV-049/r1/REPORT.md) T031 将其中 8 项换内存偏好，另两处临时根改显式私有夹具。主会话核指纹与断言，无公共偏好域写入。另 5 项不在授权内，见下。

## G3 补验与候选 · 2026-12-26 18:20 +08:00

用户明确补批 5 项。`7853aa1`，工程 `3049dc7`，`.build/g2-{int,address,thread}-01/evidence/complete-1.log`：Release、ASan、TSan 各 34 套 236 项全部通过，含 Apple Delay、两项 Spatial Mixer、两项隐藏面板；测试进程已退出。后续测试重新链接共享 scratch，旧产物指纹不再匹配，未打包它。另用 `.build/g3-rc3-10` 独立 arm64 Release，minos 26.0 SDK 27.2，按构建脚本组装，仅在包内设 3.9.0 / 390.0.10，ad-hoc。签后可执行 SHA256 `ca044258fce7c21ffde061c4c0c9ba55c04873ae982484b1f42e2b27049228ee`。`build/candidates/AudioStage-3.9.0-RC3-390.0.10.zip` SHA256 `261c54cb48b2a6874ab6b77ee6b0022ee33c6dd29745608c4be19b2fac0174b9`。`build/backups/AudioStage-RC2-390.0.9-pre-RC3-20261226-1821.zip` SHA256 `66cb7d6d388404521bd3d5e495da199c05035399f2008588a4f8fb5108db0d7e`。两包解包验签、逐文件比对通过，临时应用已清。RC 2 PID 96990 未打断，因活动音频暂停替换；尚未采样。打包与核验由唯一主会话执行，未另行独立重跑。

## G3 首轮检查与停点

- `.build/g2-int-01/` 私有 HOME、TMPDIR、AUDIOSTAGE_TEST_TMP、SwiftPM 目录、CLT TestingMacros，`swift test -c release -j 1` 正选 `filter` 加 `RoomHostTests`。最终 `evidence/offline-4.log` SHA256 `92eeb379…`；独立 `.build/g2-address-01/evidence/offline-address.log` `c2cb3f6c…`、`.build/g2-thread-01/evidence/offline-thread.log` `1e330a31…`。三轮各 34 套 231 项通过，含短耐久、故障、资源释放。开发者本人执行，非独立重复运行。
- arm64 Release `minos 26.0` SDK 27.2，二进制 `d927d3fd…`，CLT 搜索路径警告；SDK 26.5 typecheck 通过，仍有 Sendable 等警告。WMO processIO 直接调用仍见 2 retain、2 release，未见直接分配调用，不等于全链零分配。假 Surround 生命周期 24/24、隔离 staging 路径 4/4；未处理任何真实素材。性能与长期实机观察未完成。
- 未运行 BypassHistoryTests 的 Apple Delay、Discrete/Surround Spatial Mixer 三项及 VolumeWarningTests 两项 AppKit 面板；未开真实第三方插件、设备或应用、未放音。补齐授权与回归，复核候选身份和备份、活动音频及路由后方可替换。日用采样仅限用户确认的本次候选进程时长、CPU、内存，项目内每分钟一次，最长 24 小时或进程退出，不含音频、曲名和设备；尚未启动。未经用户许可不读取个人诊断或扩大采集。回退采用新提交撤销对应增量，不重置偏好或工作区。
