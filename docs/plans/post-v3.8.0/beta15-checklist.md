# v3.9.0 Beta 1.5 · Center Focus 正式落地

[决策和试听](research/beta13/README.md) · [前版](alpha42-checklist.md) · [回归](../../../Tests/AudioStageTests/CenterFocusTests.swift) · [进度](README.md)。生产 `9428771`，独立工具复现 `103a8a7`。

- 无保存值默认 Off，渲染器与菜单初态同步；显式 true/false、设备档案均保留，不写一次性迁移、不把既有启用设备全部关闭。开启后 Stereo BRIR 高通 Mid 由原 `0.780 / 0.468` 改为 `0.945 / 0.117`，保留原 √2、200 Hz 互补分频、平滑、Side、Surround 及离散 Atmos。无新控制项、无追加运行时增益匹配。Focus ABC 0.3 重建固定旧版源码，避免重复插值，未替换已安装工具。
- 首轮红测：4 个默认值断言与六档前置、中置绝对值不符。初始夹具把中置左耳索引 4 当成右耳，修为 5；旧测试的 5:3 比例及绝对能量下限不再符合明确的新调音。更新比例并收紧容差，改用独立 Double 一阶分频和平滑递推核验第六块 RMS，实测约 0.036072；新增两耳隔离脉冲与 Off→On→Off、独立偏好域及设备档案往返。无生产测试开关。
- M5 / macOS 27.2.1 / Swift 6.4.2。Release、ASan、TSan 各 120/120、17 suites，Surround 24/24、staging 4/4，26.5 SDK typecheck 通过，保留已有 AVAudioConverter 闭包跨并发捕获警告，不等于 26 真机。WMO IR processIO 静态 semaphore_signal 6、Swift retain/release 各 2、bridge 各 1，与前版一致；未见直接 objc_msgSend、AudioUnitReset、malloc 或 swift_allocObject，不代表全链无 ARC。
- 九套隔离正式预设，48/96/192 kHz，Off + Atmos 17,367,040 字节逐字节等于原版，SHA-256 `0478a628de53d58d0b4ee03682d0ad063cc823c5343382c9d4fff66fe4eed4ae`。交替开启的整分区新向量三轮一致 `28110dfa6ac3c977bfaf0c5f773a59a663723799e6041dc0c20b11d8d9f8eb67`，其中 5,754,880 字节 Atmos 与旧版相同。混合帧 27 组最大误差 4.29e−8 以下。
- 旧 Off + 0.25 × 旧差分与新版切换向量最初最大差 0.002386，始于第 31 块 Nearfield→Surround。原因是纯 Off 走快路径时不推进 Side/Rear 短延迟，非零矩阵会推进；两条历史不同，不能直接线性叠加。在旧版隔离参考链只补推进 4 条延迟、仍输出 Off，三种布局最大差降为 7.96e−8 以下。没有借此改生产 Surround。四首经授权的本地 ALAC，Hall 45–65 s，正式开启与固定旧入口的 ABC 25% 匹配整段电平后最大逐样本差 2.70e−6 以下，不含真实 AU 或物理播放。
- 串行主力 0/3210、补充 0/4720 超时。Cinema Hall/Wide Full，16ch 前 12 路，无真实 AU；三轮各列最大 P99/最大 µs：48/256 稳态 109/125、双链 210/210；96/512 稳态 233/238、双链 455/455；192/512 稳态 416/436、双链 1043/1052。非系统整机或长期保证，既有极短回调风险仍保留。

## 交付

主工作区 `build/`，独立压缩、解包、验签、比对通过。arm64 ad-hoc，minos 26.0 / SDK 27.2，未公证、未发布。

- `candidates/AudioStage-v3.9.0-beta1.5-arm64.zip`，SHA-256 `116754ee6c3be184a993be7d52bb56e5d9db3b40cf1a9b64bf160f70ec5a5bf4`，可执行 `4a86b11e989c733e308fa2504a1fac82f897e1bd288aed4bf5a14baa54cfb698`。
- 实际 Alpha 4.2 备份 `backups/AudioStage-v3.9.0-390.0.5-before-390beta15.zip`，SHA-256 `d4124ce89bc0134852052fe976046179a0c985aca64012ab12f65deeef741b4c`，可执行 `0e4e580b87a37acaa25fbe54213761ef8ea0de0218508ac5123c49faee5f8b98`。回退按交付 SOP，不删除配置。
- 其他活动输出 0，无虚拟路由恢复记录。Alpha 4.2 PID 30210 正常退出，复核路由后同卷交换，启动 `/Applications/AudioStage.app` 3.9.0 / 390.0.6，PID 37401，复核路径、签名、摘要、短时存活。默认 ZH3 96 kHz、系统扬声器 96 kHz 未改变。已清理本轮已核实的临时应用副本。未主动播放、切设备或代授权；不要求重做盲听，尚非日常验收。
